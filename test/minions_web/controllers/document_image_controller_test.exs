defmodule MinionsWeb.DocumentImageControllerTest do
  use MinionsWeb.ConnCase, async: false

  alias Minions.Workflow.Document

  @png <<0x89, "PNG\r\n", 0x1A, "\n", "rest of a png">>

  setup do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Minions.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)

    user = Ash.Seed.seed!(Minions.Accounts.User, %{email: "images@example.test"})
    {:ok, token, _claims} = AshAuthentication.Jwt.token_for_user(user)
    user = Ash.Resource.put_metadata(user, :token, token)

    document =
      Ash.create!(Document, %{title: "Plan", type: :plan}, action: :start, actor: user)

    conn =
      build_conn()
      |> init_test_session(%{})
      |> AshAuthentication.Plug.Helpers.store_in_session(user)

    %{conn: conn, document: document}
  end

  defp file(data, name \\ "shot.png") do
    path = Path.join(System.tmp_dir!(), "upload-#{System.unique_integer([:positive])}")
    File.write!(path, data)
    on_exit(fn -> File.rm(path) end)
    %Plug.Upload{path: path, filename: name, content_type: "image/png"}
  end

  test "an uploaded image is served back with its stored type", ctx do
    conn = post(ctx.conn, "/documents/#{ctx.document.id}/images", %{image: file(@png)})
    assert %{"url" => "/documents/images/" <> _ = url} = json_response(conn, 200)

    served = get(recycle(conn), url)
    assert served.status == 200
    assert served.resp_body == @png
    assert get_resp_header(served, "content-type") == ["image/png"]
    assert get_resp_header(served, "x-content-type-options") == ["nosniff"]
  end

  test "a file that isn't a supported image is refused", ctx do
    conn =
      post(ctx.conn, "/documents/#{ctx.document.id}/images", %{
        image: file("<svg onload=alert(1)>", "x.svg")
      })

    assert %{"error" => error} = json_response(conn, 422)
    assert error =~ "PNG, JPEG, GIF or WebP"
  end

  test "an unknown document or image is not found", ctx do
    conn = post(ctx.conn, "/documents/#{Ash.UUID.generate()}/images", %{image: file(@png)})
    assert json_response(conn, 404)

    assert get(ctx.conn, "/documents/images/#{Ash.UUID.generate()}").status == 404
    assert get(ctx.conn, "/documents/images/not-a-uuid").status == 404
  end

  test "an image can be deleted for good", ctx do
    conn = post(ctx.conn, "/documents/#{ctx.document.id}/images", %{image: file(@png)})
    %{"url" => url} = json_response(conn, 200)

    assert delete(recycle(conn), url).status == 204
    assert get(recycle(conn), url).status == 404
    assert json_response(delete(recycle(conn), url), 404)
  end

  test "images need a signed-in user", ctx do
    conn = post(ctx.conn, "/documents/#{ctx.document.id}/images", %{image: file(@png)})
    %{"url" => url} = json_response(conn, 200)

    assert build_conn() |> get(url) |> redirected_to() == "/sign-in"
    assert build_conn() |> delete(url) |> redirected_to() == "/sign-in"

    assert build_conn()
           |> post("/documents/#{ctx.document.id}/images", %{image: file(@png)})
           |> redirected_to() == "/sign-in"
  end
end
