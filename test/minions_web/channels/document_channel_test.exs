defmodule MinionsWeb.DocumentChannelTest do
  use Minions.DataCase, async: true

  import Phoenix.ChannelTest

  alias Minions.Workflow.{Document, DocumentRevision}

  @endpoint MinionsWeb.Endpoint
  @loopback %{peer_data: %{address: {127, 0, 0, 1}, port: 4000, ssl_cert: nil}}

  setup do
    %{user: Ash.Seed.seed!(Minions.Accounts.User, %{username: "writer"})}
  end

  defp doc(text), do: %{"ops" => [%{"insert" => text <> "\n"}]}

  defp start(actor) do
    {:ok, document} =
      Ash.create(Document, %{title: "Plan", type: :plan}, action: :start, actor: actor)

    [revision] =
      DocumentRevision
      |> Ash.Query.for_read(:history, %{document_id: document.id})
      |> Ash.read!()

    {document, revision}
  end

  defp token(user) do
    conn = Phoenix.ConnTest.build_conn() |> Ash.PlugHelpers.set_actor(user)

    %{"success" => true, "data" => token} =
      AshTypescript.Rpc.run_action(:minions, conn, %{"action" => "document_live_token"})

    token
  end

  test "starts, saves and deletes are announced once committed", %{user: user} do
    :ok = Phoenix.PubSub.subscribe(Minions.PubSub, Document.topic())
    {document, first} = start(user)
    id = document.id

    assert_receive {:documents, "created", %{documentId: ^id}}
    refute_received {:documents, "saved", %{documentId: ^id}}

    {:ok, second} =
      Ash.create(
        DocumentRevision,
        %{
          document_id: id,
          previous_id: first.id,
          previous_lock_version: first.lock_version,
          title: "Plan",
          content: doc("Next")
        },
        actor: user
      )

    second_id = second.id
    assert_receive {:documents, "saved", %{revisionId: ^second_id, newRevision: true}}

    {:ok, saved} =
      Ash.update(second, %{content: doc("Edited"), lock_version: second.lock_version},
        action: :autosave,
        actor: user
      )

    lock_version = saved.lock_version

    assert_receive {:documents, "saved",
                    %{
                      documentId: ^id,
                      revisionId: ^second_id,
                      lockVersion: ^lock_version,
                      newRevision: false
                    }}

    :ok = Ash.destroy(document, actor: user)
    assert_receive {:documents, "deleted", %{documentId: ^id}}
  end

  test "a refused save is not announced", %{user: user} do
    {_document, first} = start(user)
    :ok = Phoenix.PubSub.subscribe(Minions.PubSub, Document.topic())
    first_id = first.id

    assert {:error, _} =
             Ash.update(first, %{content: doc("Stale"), lock_version: first.lock_version + 5},
               action: :autosave,
               actor: user
             )

    refute_receive {:documents, "saved", %{revisionId: ^first_id}}
  end

  test "a signed-in user's token joins the channel, which pushes the news", %{user: user} do
    {:ok, socket} =
      connect(MinionsWeb.DocumentSocket, %{"token" => token(user)}, connect_info: @loopback)

    assert socket.id == "documents:user:#{user.id}"
    {:ok, _, _socket} = subscribe_and_join(socket, MinionsWeb.DocumentChannel, "documents")

    {document, _first} = start(user)
    id = document.id

    assert_push "created", %{documentId: ^id}
  end

  test "the socket refuses a bad token and non-loopback peers", %{user: user} do
    assert :error =
             connect(MinionsWeb.DocumentSocket, %{"token" => "forged"}, connect_info: @loopback)

    assert :error =
             connect(MinionsWeb.DocumentSocket, %{"token" => token(user)},
               connect_info: %{peer_data: %{address: {10, 0, 0, 2}, port: 4000, ssl_cert: nil}}
             )
  end

  test "no token without a signed-in user" do
    assert %{"success" => false} =
             AshTypescript.Rpc.run_action(:minions, Phoenix.ConnTest.build_conn(), %{
               "action" => "document_live_token"
             })
  end
end
