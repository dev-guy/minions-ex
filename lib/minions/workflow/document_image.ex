defmodule Minions.Workflow.DocumentImage do
  @moduledoc """
  An image in a document, stored in the database. A document's content links
  to it by `url/1`. Each document keeps its own copy, stored once per document
  however often it's pasted. An image no version uses is swept away
  (`sweep/1`); deleting one, or its document, removes it everywhere.
  """

  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer

  require Ash.Query

  @max_bytes 5 * 1024 * 1024
  # An upload is linked by the save that follows it; until then it's unused.
  @sweep_grace "1 hour"
  @path "/documents/images/"
  @url ~r"\A/documents/images/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\z"

  def max_bytes, do: @max_bytes
  def url(%__MODULE__{id: id}), do: @path <> id

  postgres do
    table "document_images"
    repo Minions.Repo

    references do
      reference :document, on_delete: :delete
    end
  end

  actions do
    defaults [:read, :destroy]

    # The bytes of a pasted, dropped or chosen image. The type comes from the
    # bytes, never from the browser.
    create :upload do
      accept [:document_id]
      argument :data, :binary, allow_nil?: false
      upsert? true
      upsert_identity :unique_content
      upsert_fields [:uploaded_at]

      change fn changeset, _context ->
        data = Ash.Changeset.get_argument(changeset, :data)

        case content_type(data) do
          _ when byte_size(data) > @max_bytes ->
            Ash.Changeset.add_error(changeset,
              field: :data,
              message: "Images can be up to #{div(@max_bytes, 1024 * 1024)} MB"
            )

          nil ->
            Ash.Changeset.add_error(changeset,
              field: :data,
              message: "Images must be PNG, JPEG, GIF or WebP"
            )

          type ->
            Ash.Changeset.force_change_attributes(changeset, %{
              data: data,
              content_type: type,
              byte_size: byte_size(data),
              uploaded_at: DateTime.utc_now(),
              sha256: :crypto.hash(:sha256, data) |> Base.encode16(case: :lower)
            })
        end
      end
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :content_type, :string, allow_nil?: false
    attribute :byte_size, :integer, allow_nil?: false
    attribute :sha256, :string, allow_nil?: false
    attribute :data, :binary, allow_nil?: false
    create_timestamp :inserted_at
    # The last time it was uploaded, which an upload of the same bytes renews.
    attribute :uploaded_at, :utc_datetime_usec, allow_nil?: false
  end

  relationships do
    belongs_to :document, Minions.Workflow.Document, allow_nil?: false
  end

  identities do
    identity :unique_content, [:document_id, :sha256]
  end

  defp content_type(<<0x89, "PNG\r\n", 0x1A, "\n", _::binary>>), do: "image/png"
  defp content_type(<<0xFF, 0xD8, 0xFF, _::binary>>), do: "image/jpeg"
  defp content_type(<<"GIF8", v, "a", _::binary>>) when v in [?7, ?9], do: "image/gif"
  defp content_type(<<"RIFF", _::32, "WEBP", _::binary>>), do: "image/webp"
  defp content_type(_), do: nil

  @doc """
  Makes every image in a Quill Delta one of `document_id`'s own: an image of
  another document, from a copy or a paste, is copied in and its link
  rewritten. A deleted image is dropped. Fails on an embedded image or an
  outside link.
  """
  def adopt(%{"ops" => ops} = content, document_id) when is_list(ops) do
    ops
    |> Enum.reduce_while({:ok, [], %{}}, fn op, {:ok, acc, seen} ->
      case adopt_op(op, document_id, seen) do
        {:ok, :drop, seen} -> {:cont, {:ok, acc, seen}}
        {:ok, op, seen} -> {:cont, {:ok, [op | acc], seen}}
        {:error, message} -> {:halt, {:error, message}}
      end
    end)
    |> case do
      {:ok, ops, _} -> {:ok, Map.put(content, "ops", Enum.reverse(ops))}
      error -> error
    end
  end

  def adopt(content, _document_id), do: {:ok, content}

  defp adopt_op(%{"insert" => %{"image" => src}} = op, document_id, seen) do
    with {:ok, id} <- image_id(src),
         {:ok, own} <- own_image(id, document_id, seen) do
      seen = Map.put(seen, id, own)

      if own,
        do: {:ok, put_in(op, ["insert", "image"], @path <> own), seen},
        else: {:ok, :drop, seen}
    end
  end

  defp adopt_op(op, _document_id, seen), do: {:ok, op, seen}

  defp image_id(src) when is_binary(src) do
    case Regex.run(@url, src) do
      [_, id] -> {:ok, id}
      nil -> {:error, "Images must be uploaded, not embedded or linked"}
    end
  end

  defp image_id(_), do: {:error, "Images must be uploaded, not embedded or linked"}

  defp own_image(id, _document_id, seen) when is_map_key(seen, id), do: {:ok, seen[id]}

  defp own_image(id, document_id, _seen) do
    __MODULE__
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id, :document_id])
    |> Ash.read_one(authorize?: false)
    |> case do
      {:ok, %{document_id: ^document_id}} -> {:ok, id}
      {:ok, %{}} -> copy(id, document_id)
      {:ok, nil} -> {:ok, nil}
      {:error, error} -> {:error, Exception.message(Ash.Error.to_error_class(error))}
    end
  end

  defp copy(id, document_id) do
    with {:ok, source} <- Ash.get(__MODULE__, id, authorize?: false),
         {:ok, image} <-
           Ash.create(__MODULE__, %{document_id: document_id, data: source.data},
             action: :upload,
             authorize?: false
           ) do
      {:ok, image.id}
    else
      {:error, error} -> {:error, Exception.message(Ash.Error.to_error_class(error))}
    end
  end

  @doc """
  Deletes `document_id`'s images that no version of it links to, once they're
  older than the grace period, so an upload isn't lost before its save.
  """
  def sweep(document_id) do
    Minions.Repo.query!(
      """
      DELETE FROM document_images AS i
      WHERE i.document_id = $1::text::uuid
        AND i.uploaded_at < (now() AT TIME ZONE 'utc') - interval '#{@sweep_grace}'
        AND NOT EXISTS (
          SELECT 1 FROM document_revisions AS r
          WHERE r.document_id = i.document_id
            AND strpos(r.content::text, '#{@path}' || i.id::text) > 0
        )
      """,
      [document_id]
    )

    :ok
  end
end
