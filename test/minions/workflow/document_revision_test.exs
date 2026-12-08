defmodule Minions.DocumentRevisionTest do
  use Minions.DataCase, async: true

  alias Minions.Workflow.{Document, DocumentRevision}

  setup do
    user =
      Ash.Seed.seed!(Minions.Accounts.User, %{
        username: "writer",
        email: "writer@example.com",
        first_name: "Pat",
        last_name: "Lee"
      })

    viewer = Ash.Seed.seed!(Minions.Accounts.User, %{username: "viewer"})

    %{user: user, viewer: viewer}
  end

  defp start(title, actor, type \\ :plan) do
    {:ok, document} =
      Ash.create(Document, %{title: title, type: type}, action: :start, actor: actor)

    [first] = Ash.read!(history(document))
    {document, first}
  end

  defp history(document),
    do: Ash.Query.for_read(DocumentRevision, :history, %{document_id: document.id})

  defp append(document, previous, attrs, actor) do
    attrs =
      Map.merge(
        %{
          document_id: document.id,
          previous_id: previous.id,
          previous_lock_version: previous.lock_version,
          title: previous.title,
          content: previous.content
        },
        attrs
      )

    Ash.create(DocumentRevision, attrs, actor: actor)
  end

  defp autosave(revision, attrs, actor) do
    attrs = Map.put_new(attrs, :lock_version, revision.lock_version)
    Ash.update(revision, attrs, action: :autosave, actor: actor)
  end

  defp doc(text), do: %{"ops" => [%{"insert" => text <> "\n"}]}

  defp seed_at(document, user, time) do
    at = DateTime.from_naive!(time, "Etc/UTC")

    Ash.Seed.seed!(DocumentRevision, %{
      document_id: document.id,
      author_id: user.id,
      title: "Plan",
      content: doc(to_string(time)),
      inserted_at: at,
      updated_at: at
    })
  end

  defp thinned(document, per_hour, offset \\ 0) do
    DocumentRevision
    |> Ash.Query.for_read(:history, %{
      document_id: document.id,
      per_hour: per_hour,
      utc_offset_minutes: offset
    })
    |> Ash.read!()
    |> Enum.map(& &1.id)
  end

  test "history thinned per hour keeps the last version of each slot and the first",
       %{user: user} do
    {document, first} = start("Plan", user)
    a = seed_at(document, user, ~N[2026-12-08 04:05:00])
    b = seed_at(document, user, ~N[2026-12-08 04:25:00])
    c = seed_at(document, user, ~N[2026-12-08 04:35:00])
    d = seed_at(document, user, ~N[2026-12-08 04:55:00])
    e = seed_at(document, user, ~N[2026-12-08 05:10:00])

    all = Enum.map(Ash.read!(history(document)), & &1.id)
    assert length(all) == 6

    # 04:00–04:30 keeps b, 04:30–05:00 keeps d, 05:00–05:30 keeps e.
    assert Enum.sort(thinned(document, 2)) == Enum.sort([first.id, b.id, d.id, e.id])
    assert Enum.sort(thinned(document, 1)) == Enum.sort([first.id, d.id, e.id])

    # At UTC+5:30 (offset -330) local hours start at :30 UTC, so 04:30–05:30 is one hour.
    assert Enum.sort(thinned(document, 1, -330)) == Enum.sort([first.id, b.id, e.id])

    in_range = fn from, to ->
      DocumentRevision
      |> Ash.Query.for_read(:history, %{document_id: document.id, from: from, to: to})
      |> Ash.read!()
      |> Enum.map(& &1.id)
    end

    # From is inclusive, to is exclusive; either may be left out.
    assert in_range.(~U[2026-12-08 04:25:00Z], ~U[2026-12-08 04:55:00Z]) == [c.id, b.id]
    assert in_range.(nil, ~U[2026-12-08 04:25:00Z]) == [a.id]
    assert in_range.(~U[2026-12-08 05:00:00Z], ~U[2026-12-08 06:00:00Z]) == [e.id]
  end

  test "the Documents RPC returns a new document and its initial revision", %{user: user} do
    conn = Phoenix.ConnTest.build_conn() |> Ash.PlugHelpers.set_actor(user)

    assert %{
             "success" => true,
             "data" => %{"id" => id, "title" => "New note", "type" => "note"}
           } =
             AshTypescript.Rpc.run_action(:minions, conn, %{
               "action" => "start_document",
               "input" => %{"title" => "New note", "type" => "note"},
               "fields" => ["id", "title", "type", "insertedAt"]
             })

    assert %{"success" => true, "data" => [%{"id" => ^id, "title" => "New note"}]} =
             AshTypescript.Rpc.run_action(:minions, conn, %{
               "action" => "list_documents",
               "fields" => ["id", "title", "type"]
             })

    assert %{
             "success" => true,
             "data" => %{"results" => [%{"title" => "New note", "kind" => "created"}]}
           } =
             AshTypescript.Rpc.run_action(:minions, conn, %{
               "action" => "list_document_revisions",
               "input" => %{"documentId" => id},
               "fields" => ["title", "kind"],
               "page" => %{"limit" => 1, "offset" => 0, "count" => true}
             })
  end

  test "lists separately created documents newest first with their types and current titles",
       %{user: user} do
    {first, original} = start("First", user)
    {second, blank} = start("Second", user, :note)
    assert blank.content == %{"ops" => []}
    assert blank.kind == :created

    assert {:ok, edited} =
             append(first, original, %{title: " Renamed ", content: doc("Ship it")}, user)

    assert edited.kind == :edit
    assert edited.title == "Renamed"
    assert edited.author_id == user.id

    documents = Ash.read!(Ash.Query.load(Ash.Query.for_read(Document, :list), :title))

    assert Enum.map(documents, &{&1.id, &1.type, &1.title}) == [
             {second.id, :note, "Second"},
             {first.id, :plan, "Renamed"}
           ]

    page = Ash.read!(history(first), page: [limit: 1, offset: 1, count: true])
    assert Enum.map(page.results, & &1.id) == [original.id]
    assert page.count == 2
    refute page.more?
    assert Enum.map(Ash.read!(history(first)), & &1.id) == [edited.id, original.id]
    assert Enum.map(Ash.read!(history(second)), & &1.id) == [blank.id]
  end

  test "signed-in users see revision authors without being able to read users", %{
    user: user,
    viewer: viewer
  } do
    {document, first} = start("Plan", user)
    assert {:ok, _} = append(document, first, %{content: doc("Ship it")}, viewer)

    authors =
      DocumentRevision
      |> Ash.Query.for_read(:history, %{document_id: document.id}, actor: viewer)
      |> Ash.Query.load(:author_name)
      |> Ash.read!()
      |> Enum.map(& &1.author_name)

    assert authors == ["viewer", "Pat Lee"]
    refute match?({:ok, [_ | _]}, Ash.read(Minions.Accounts.User, actor: viewer))
  end

  test "auto-save updates the latest revision of the selected document only", %{
    user: user,
    viewer: viewer
  } do
    {document, first} = start("First", user)
    {other, other_revision} = start("Other document", user)

    assert {:ok, saved} = autosave(first, %{title: "Revised", content: doc("Better")}, user)
    assert saved.id == first.id
    assert saved.kind == :created
    assert saved.lock_version == 2
    assert [%{title: "Revised"}] = Ash.read!(history(document))
    assert [%{id: id, title: "Other document"}] = Ash.read!(history(other))
    assert id == other_revision.id
    assert {:error, _} = autosave(saved, %{content: doc("Mine")}, viewer)

    assert [true, false] =
             Enum.map([user, viewer], fn actor ->
               Ash.load!(saved, :authored_by_me, actor: actor).authored_by_me
             end)
  end

  test "rejects stale writes, changes to earlier revisions, and cross-document bases", %{
    user: user
  } do
    {document, first} = start("Plan", user)
    {other, unrelated} = start("Other", user)
    assert {:ok, saved} = autosave(first, %{content: doc("Mine")}, user)

    assert {:error, _} = autosave(first, %{content: doc("Theirs")}, user)
    assert {:error, _} = append(document, first, %{title: "Stale"}, user)
    assert {:error, _} = append(document, unrelated, %{title: "Wrong document"}, user)
    assert {:error, _} = append(other, saved, %{title: "Wrong document"}, user)

    assert {:ok, appended} = append(document, saved, %{title: "Current"}, user)
    assert {:error, _} = autosave(saved, %{content: doc("Rewrite")}, user)
    assert {:error, _} = append(document, saved, %{title: "Outdated"}, user)
    assert Ash.get!(DocumentRevision, first.id).content == doc("Mine")
    assert Enum.map(Ash.read!(history(document)), & &1.id) == [appended.id, first.id]
  end

  test "a copy starts with the given content in a history of its own", %{user: user} do
    {:ok, copy} =
      Ash.create(Document, %{title: "Copy of Plan", type: :plan, content: doc("Steps")},
        action: :start,
        actor: user
      )

    assert [%{title: "Copy of Plan", content: content, kind: :created}] =
             Ash.read!(history(copy))

    assert content == doc("Steps")

    assert {:error, _} =
             Ash.create(Document, %{title: "Bad", type: :plan, content: %{"ops" => "hi"}},
               action: :start,
               actor: user
             )
  end

  test "deleting a document deletes its history", %{user: user} do
    {document, first} = start("Doomed", user)
    {:ok, _} = append(document, first, %{title: "Doomed 2"}, user)
    {kept, _} = start("Kept", user)

    assert :ok = Ash.destroy(document, actor: user)
    assert Enum.map(Ash.read!(Document), & &1.id) == [kept.id]
    assert [%{document_id: kept_id}] = Ash.read!(DocumentRevision)
    assert kept_id == kept.id
  end

  test "invalid documents roll back and invalid edits are rejected", %{user: user} do
    create = fn attrs -> Ash.create(Document, attrs, action: :start, actor: user) end
    assert {:error, _} = create.(%{title: " ", type: :plan})
    assert {:error, _} = create.(%{title: "Untyped"})
    assert {:error, _} = create.(%{title: "Unknown type", type: :memo})

    assert {:error, _} =
             Ash.create(Document, %{title: "Missing author", type: :note}, action: :start)

    assert Ash.read!(Document) == []
    assert Ash.read!(DocumentRevision) == []

    {document, initial} = start("Plan", user)
    assert {:error, _} = append(document, initial, %{content: %{"text" => "hi"}}, user)
    assert {:error, _} = append(document, initial, %{content: %{"ops" => "hi"}}, user)
    assert {:error, _} = append(document, initial, %{title: " "}, user)
    assert Enum.map(Ash.read!(history(document)), & &1.id) == [initial.id]
  end
end
