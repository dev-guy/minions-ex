defmodule Minions.DocumentImageTest do
  use Minions.DataCase, async: true

  require Ash.Query
  alias Minions.Workflow.{Document, DocumentImage, DocumentRevision}

  @png <<0x89, "PNG\r\n", 0x1A, "\n", "rest of a png">>
  @gif "GIF89a and the rest"

  setup do
    %{user: Ash.Seed.seed!(Minions.Accounts.User, %{username: "writer"})}
  end

  defp start(actor, content \\ %{"ops" => [%{"insert" => "\n"}]}) do
    Ash.create!(Document, %{title: "Plan", type: :plan, content: content},
      action: :start,
      actor: actor
    )
  end

  defp upload(document, data),
    do: Ash.create(DocumentImage, %{document_id: document.id, data: data}, action: :upload)

  defp latest(document) do
    DocumentRevision
    |> Ash.Query.for_read(:history, %{document_id: document.id})
    |> Ash.read_first!()
  end

  defp with_image(url), do: %{"ops" => [%{"insert" => %{"image" => url}}, %{"insert" => "\n"}]}

  defp image_urls(%{"ops" => ops}),
    do: for(%{"insert" => %{"image" => url}} <- ops, do: url)

  defp images(document) do
    DocumentImage
    |> Ash.Query.filter(document_id == ^document.id)
    |> Ash.read!()
  end

  test "an upload takes its type from the bytes and is stored once per document", ctx do
    document = start(ctx.user)
    {:ok, image} = upload(document, @png)
    assert image.content_type == "image/png"
    assert image.byte_size == byte_size(@png)

    assert {:ok, %{id: same}} = upload(document, @png)
    assert same == image.id

    assert {:ok, %{content_type: "image/gif"}} = upload(document, @gif)
    assert length(images(document)) == 2
  end

  test "an upload must be a supported image within the size limit", ctx do
    document = start(ctx.user)
    assert {:error, %Ash.Error.Invalid{}} = upload(document, "<svg></svg>")

    too_big = @png <> :binary.copy("x", DocumentImage.max_bytes())
    assert {:error, %Ash.Error.Invalid{}} = upload(document, too_big)
  end

  test "saving another document's image copies it into this one", ctx do
    source = start(ctx.user)
    {:ok, image} = upload(source, @png)
    url = DocumentImage.url(image)

    copy = start(ctx.user, with_image(url))
    [copied] = images(copy)
    assert copied.id != image.id
    assert copied.data == @png
    assert image_urls(latest(copy).content) == [DocumentImage.url(copied)]

    revision = latest(copy)

    {:ok, saved} =
      Ash.update(revision, %{content: with_image(url), lock_version: revision.lock_version},
        action: :autosave,
        actor: ctx.user
      )

    assert image_urls(saved.content) == [DocumentImage.url(copied)]
    assert length(images(copy)) == 1

    Ash.destroy!(source)
    assert [%{data: @png}] = images(copy)
  end

  test "a document's own images are kept as they are", ctx do
    document = start(ctx.user)
    {:ok, image} = upload(document, @png)
    revision = latest(document)
    content = with_image(DocumentImage.url(image))

    {:ok, saved} =
      Ash.update(revision, %{content: content, lock_version: revision.lock_version},
        action: :autosave,
        actor: ctx.user
      )

    assert saved.content == content
  end

  test "embedded and outside images are rejected", ctx do
    document = start(ctx.user)
    revision = latest(document)

    for url <- ["data:image/png;base64,iVBORw0KGgo=", "https://example.com/cat.png"] do
      assert {:error, %Ash.Error.Invalid{}} =
               Ash.update(revision, %{content: with_image(url), lock_version: 1},
                 action: :autosave,
                 actor: ctx.user
               )
    end
  end

  test "a deleted image is dropped when content linking to it is saved", ctx do
    document = start(ctx.user)
    {:ok, image} = upload(document, @png)
    Ash.destroy!(image)
    revision = latest(document)

    {:ok, saved} =
      Ash.update(
        revision,
        %{content: with_image(DocumentImage.url(image)), lock_version: revision.lock_version},
        action: :autosave,
        actor: ctx.user
      )

    assert image_urls(saved.content) == []
  end

  defp age(image, seconds) do
    Minions.Repo.query!(
      "UPDATE document_images SET uploaded_at = uploaded_at - make_interval(secs => $2) WHERE id = $1::text::uuid",
      [image.id, seconds]
    )
  end

  test "a save sweeps away old images no version uses", ctx do
    document = start(ctx.user)
    {:ok, kept} = upload(document, @png)
    {:ok, unused} = upload(document, @gif)
    {:ok, fresh} = upload(document, @gif <> "!")
    age(kept, 7200)
    age(unused, 7200)

    first = latest(document)

    {:ok, with_kept} =
      Ash.update(
        first,
        %{content: with_image(DocumentImage.url(kept)), lock_version: first.lock_version},
        action: :autosave,
        actor: ctx.user
      )

    ids = Enum.map(images(document), & &1.id)
    assert kept.id in ids
    assert fresh.id in ids
    refute unused.id in ids

    # A newer version without the image keeps it while an older one has it.
    {:ok, _} =
      Ash.create(
        DocumentRevision,
        %{
          document_id: document.id,
          previous_id: with_kept.id,
          previous_lock_version: with_kept.lock_version,
          title: with_kept.title,
          content: %{"ops" => [%{"insert" => "text\n"}]}
        },
        actor: ctx.user
      )

    assert kept.id in Enum.map(images(document), & &1.id)
  end

  test "uploading an image again renews it", ctx do
    document = start(ctx.user)
    {:ok, image} = upload(document, @png)
    age(image, 7200)
    {:ok, again} = upload(document, @png)
    assert again.id == image.id
    assert DateTime.diff(DateTime.utc_now(), again.uploaded_at) < 60
  end

  test "deleting a document deletes its images", ctx do
    document = start(ctx.user)
    {:ok, _} = upload(document, @png)
    Ash.destroy!(document)
    assert Ash.read!(DocumentImage) == []
  end
end
