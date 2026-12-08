defmodule MinionsWeb.DocumentImageController do
  use MinionsWeb, :controller

  require Ash.Query
  alias Minions.Workflow.{Document, DocumentImage}

  # Stores an uploaded image in a document; answers with the URL to link to.
  def create(conn, %{"document_id" => document_id, "image" => %Plug.Upload{path: path}}) do
    with {:document, {:ok, %Document{id: id}}} <-
           {:document, Ash.get(Document, document_id, actor: actor(conn))},
         {:ok, data} <- read_upload(path),
         {:ok, image} <-
           Ash.create(DocumentImage, %{document_id: id, data: data},
             action: :upload,
             actor: actor(conn)
           ) do
      json(conn, %{url: DocumentImage.url(image)})
    else
      {:document, _} -> error(conn, 404, "This document no longer exists")
      {:error, :too_large} -> error(conn, 413, too_large())
      {:error, %Ash.Error.Invalid{} = error} -> error(conn, 422, message(error))
      {:error, _} -> error(conn, 500, "Could not store the image")
    end
  end

  def create(conn, _params), do: error(conn, 400, "Choose an image to upload")

  def show(conn, %{"id" => id}) do
    image =
      with {:ok, id} <- Ecto.UUID.cast(id) do
        DocumentImage
        |> Ash.Query.filter(id == ^id)
        |> Ash.Query.select([:content_type, :data])
        |> Ash.read_one!(actor: actor(conn))
      end

    case image do
      %DocumentImage{} ->
        conn
        |> put_resp_content_type(image.content_type, nil)
        |> put_resp_header("x-content-type-options", "nosniff")
        |> put_resp_header("content-disposition", "inline")
        # An image never changes; a new one gets a new URL.
        |> put_resp_header("cache-control", "private, max-age=31536000, immutable")
        |> send_resp(200, image.data)

      _ ->
        send_resp(conn, 404, "Not found")
    end
  end

  # Deletes an image for good: earlier versions that show it lose it too.
  def delete(conn, %{"id" => id}) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %DocumentImage{} = image <-
           DocumentImage
           |> Ash.Query.filter(id == ^id)
           |> Ash.Query.select([:id])
           |> Ash.read_one!(actor: actor(conn)),
         :ok <- Ash.destroy(image, actor: actor(conn)) do
      send_resp(conn, 204, "")
    else
      _ -> error(conn, 404, "This image no longer exists")
    end
  end

  defp actor(conn), do: conn.assigns[:current_user]

  # Reads at most one byte past the limit, so a huge upload isn't loaded whole.
  defp read_upload(path) do
    limit = DocumentImage.max_bytes()

    with {:ok, file} <- File.open(path, [:read, :binary]) do
      data = IO.binread(file, limit + 1)
      File.close(file)

      case data do
        data when is_binary(data) and byte_size(data) > limit -> {:error, :too_large}
        data when is_binary(data) -> {:ok, data}
        _ -> {:ok, ""}
      end
    end
  end

  defp too_large, do: "Images can be up to #{div(DocumentImage.max_bytes(), 1024 * 1024)} MB"

  defp message(error),
    do: error.errors |> Enum.map_join("\n", &Exception.message/1)

  defp error(conn, status, message),
    do: conn |> put_status(status) |> json(%{error: message})
end
