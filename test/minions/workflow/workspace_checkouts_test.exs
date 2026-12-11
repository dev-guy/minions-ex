defmodule Minions.WorkspaceCheckoutsTest do
  use Minions.DataCase, async: false

  alias Minions.LocalGit.{Command, Paths, WorkspaceCheckouts}

  alias Minions.Workflow.{
    Actions,
    Commands,
    Store,
    ScanRoot,
    Repository,
    Ticket,
    Reservation,
    WorkItem
  }

  setup do
    root = Path.join(System.tmp_dir!(), "minions-picker-#{Ash.UUID.generate()}")
    File.mkdir_p!(root)
    root = Paths.canonical!(root)
    Store.create(ScanRoot, %{path: root})
    actor = Ash.Seed.seed!(Minions.Accounts.User, %{email: "picker@example.test"})

    ticket =
      Store.create(Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: "PICK-1",
        title: "Pick a checkout"
      })

    on_exit(fn -> File.rm_rf!(root) end)
    %{root: root, actor: actor, ticket: ticket}
  end

  test "scan root picker browses outside configured roots without changing them", %{
    root: root,
    actor: actor
  } do
    parent = Path.dirname(root)
    File.mkdir!(Path.join(root, "child"))
    File.mkdir!(Path.join(root, ".hidden"))
    File.write!(Path.join(root, "file"), "contents")

    assert {:ok, %{path: ^parent, children: siblings}} =
             Actions.run(:browse_scan_roots, %{path: parent}, actor)

    assert Enum.any?(siblings, &(&1.path == root))
    assert %{children: folders, parent: ^parent} = WorkspaceCheckouts.browse_scan_roots(root)
    assert Enum.map(folders, & &1.name) == [".hidden", "child"]
    assert [%{path: ^root}] = Store.all(ScanRoot)
  end

  test "scan root picker starts at home and reports invalid paths", %{root: root, actor: actor} do
    home = Paths.canonical!(System.user_home!())
    assert %{path: ^home} = WorkspaceCheckouts.browse_scan_roots(nil)
    File.write!(Path.join(root, "file"), "contents")
    assert {:error, _} = Actions.run(:browse_scan_roots, %{path: Path.join(root, "file")}, actor)

    assert {:error, _} =
             Actions.run(:browse_scan_roots, %{path: Path.join(root, "missing")}, actor)
  end

  test "browsing includes hidden folders and distinguishes a truly empty directory", %{root: root} do
    empty = Path.join(root, "empty")
    hidden = Path.join(root, ".hidden")
    File.mkdir!(empty)
    File.mkdir!(hidden)
    File.write!(Path.join(root, "file"), "contents")
    assert %{kind: "empty", children: []} = WorkspaceCheckouts.browse(empty)
    assert %{kind: "nonempty", children: folders} = WorkspaceCheckouts.browse(root)
    assert Enum.map(folders, & &1.name) == [".hidden", "empty"]
  end

  test "all entries, including hidden and broken symlinks, prevent cloning", %{root: root} do
    for {kind, name} <- [
          file: "file",
          file: ".hidden",
          directory: "folder",
          directory: ".folder",
          symlink: "link",
          symlink: ".link"
        ] do
      path = Path.join(root, "case-#{name}")
      File.mkdir!(path)
      entry = Path.join(path, name)

      case kind do
        :file -> File.write!(entry, "keep")
        :directory -> File.mkdir!(entry)
        :symlink -> File.ln_s!(Path.join(root, "missing"), entry)
      end

      assert %{kind: "nonempty"} = WorkspaceCheckouts.browse(path)

      assert_raise Minions.Workflow.Error, ~r/not empty/, fn ->
        WorkspaceCheckouts.prepare(path, nil)
      end

      assert {:ok, [^name]} = File.ls(path)
    end
  end

  test "cloning into a new folder refuses unsafe targets and leaves nothing behind", %{
    root: root,
    actor: actor
  } do
    unsupported =
      Store.create(Repository, %{name: "example/other", remote: "https://example.test/other.git"})

    assert {:error, %{code: "unsupported_remote"}} =
             Actions.run(
               :clone_workspace_checkout,
               %{parent: root, name: "other", repository_id: unsupported.id},
               actor
             )

    refute File.exists?(Path.join(root, "other"))

    File.mkdir!(Path.join(root, "taken"))

    assert_raise Minions.Workflow.Error, ~r/already exists/, fn ->
      WorkspaceCheckouts.clone_into(root, "taken", unsupported.id)
    end

    assert_raise Minions.Workflow.Error, ~r/Choose a repository/, fn ->
      WorkspaceCheckouts.clone_into(root, "missing-repo", nil)
    end

    refute File.exists?(Path.join(root, "missing-repo"))

    repo = Path.join(root, "repo")
    File.mkdir_p!(Path.join(repo, "nested"))
    {_, 0} = Command.run("git", ["init", "-q", repo])

    assert_raise Minions.Workflow.Error, ~r/inside a Git checkout/, fn ->
      WorkspaceCheckouts.clone_into(Path.join(repo, "nested"), "clone", unsupported.id)
    end

    refute File.exists?(Path.join([repo, "nested", "clone"]))
  end

  test "root boundaries reject traversal, symlink escapes and disabled roots", %{root: root} do
    File.ln_s!(Path.dirname(root), Path.join(root, "escape"))

    for path <- [Path.join(root, ".."), Path.join(root, "escape")] do
      assert_raise Minions.Workflow.Error, ~r/outside/, fn ->
        WorkspaceCheckouts.browse(path)
      end
    end

    [scan_root] = Store.all(ScanRoot)
    Store.update(scan_root, %{enabled: false})
    assert_raise Minions.Workflow.Error, ~r/outside/, fn -> WorkspaceCheckouts.browse(root) end
  end

  test "creating a folder is confined to the selected parent and never replaces entries", %{
    root: root
  } do
    assert %{path: path} = WorkspaceCheckouts.create_directory(root, "new")
    assert path == Path.join(root, "new")
    assert File.ls!(path) == []

    for name <- ["", ".", "..", "../escape", "nested/child", "back\\slash"] do
      assert_raise Minions.Workflow.Error, fn ->
        WorkspaceCheckouts.create_directory(root, name)
      end
    end

    assert_raise Minions.Workflow.Error, ~r/already exists/, fn ->
      WorkspaceCheckouts.create_directory(root, "new")
    end
  end

  test "existing checkout infers its repository and reserves for the ticket", context do
    path = checkout(context.root)
    assert %{repository: "example/picker", kind: "checkout"} = WorkspaceCheckouts.browse(path)

    assert {:ok, result} =
             Actions.run(
               :start_ticket_workspace,
               %{ticket_id: context.ticket.id, path: path},
               context.actor
             )

    reservation = Store.get(Reservation, result.id)
    item = Store.get(WorkItem, result.work_item_id)
    repository = Store.get(Repository, item.repository_id)
    assert repository.name == "example/picker"
    assert reservation.work_item_id == item.id
    assert item.branch == "main"

    assert {:error, %{code: "checkout_reserved"}} =
             Actions.run(
               :start_ticket_workspace,
               %{ticket_id: context.ticket.id, path: path},
               context.actor
             )
  end

  test "reuse choices preserve an existing workspace", context do
    path = checkout(context.root)
    checkout = WorkspaceCheckouts.prepare(path, nil)

    item =
      Store.create(WorkItem, %{
        ticket_id: context.ticket.id,
        repository_id: checkout.repository_id,
        branch: "previous",
        status: "in_development"
      })

    args = %{ticket_id: context.ticket.id, path: path}

    assert {:ok, %{requires_work_item_choice: true, work_items: [%{id: id}]}} =
             Actions.run(:start_ticket_workspace, args, context.actor)

    assert id == item.id

    assert {:ok, %{work_item_id: ^id}} =
             Actions.run(:start_ticket_workspace, Map.put(args, :work_item_id, id), context.actor)

    assert Store.get(WorkItem, id).branch == "previous"
  end

  test "cloning requires a repository and rechecks entries even after browsing", context do
    path = Path.join(context.root, "empty")
    File.mkdir!(path)

    assert {:error, %{code: "repository_required"}} =
             Actions.run(
               :start_ticket_workspace,
               %{ticket_id: context.ticket.id, path: path},
               context.actor
             )

    assert %{kind: "empty"} = WorkspaceCheckouts.browse(path)
    File.write!(Path.join(path, ".changed"), "keep")

    assert {:error, %{code: "directory_not_empty"}} =
             Actions.run(
               :start_ticket_workspace,
               %{ticket_id: context.ticket.id, path: path, repository_id: Ash.UUID.generate()},
               context.actor
             )

    assert File.read!(Path.join(path, ".changed")) == "keep"
  end

  test "checkout converts a plain checkout using the selected repository and retains its identity",
       context do
    source = checkout(context.root)

    repo =
      Store.create(Repository, %{
        name: "example/picker",
        remote: "https://github.com/example/picker.git"
      })

    path = Path.join(context.root, "destination")
    File.mkdir!(path)

    variables = %{
      "GIT_CONFIG_COUNT" => "1",
      "GIT_CONFIG_KEY_0" => "url.file://#{source}.insteadOf",
      "GIT_CONFIG_VALUE_0" => repo.remote
    }

    previous = Map.new(variables, fn {key, _} -> {key, System.get_env(key)} end)
    System.put_env(variables)

    on_exit(fn ->
      Enum.each(previous, fn
        {key, nil} -> System.delete_env(key)
        {key, value} -> System.put_env(key, value)
      end)
    end)

    checkout = WorkspaceCheckouts.add(path)
    Store.update(checkout, %{title: "My checkout"})
    assert is_nil(checkout.repository_id)

    assert {:ok, %{id: checkout_id, path: ^path}} =
             Minions.Workflow.Commands
             |> Ash.ActionInput.for_action(
               :prepare_workspace_checkout,
               %{path: path, repository_id: repo.id},
               actor: context.actor
             )
             |> Ash.run_action()

    assert checkout_id == checkout.id
    updated = Store.get(Minions.Workflow.Checkout, checkout.id)
    assert updated.repository_id == repo.id
    assert updated.kind == "clone"
    assert updated.title == "My checkout"
    assert Store.all(Reservation) == []

    assert {:ok, %{work_item_id: id}} =
             Actions.run(
               :start_ticket_workspace,
               %{ticket_id: context.ticket.id, path: path, repository_id: repo.id},
               context.actor
             )

    assert Store.get(WorkItem, id).repository_id == repo.id
    assert %{kind: "checkout", repository: "example/picker"} = WorkspaceCheckouts.browse(path)
  end

  test "checkout picker registers a checkout without reserving a ticket", context do
    path = checkout(context.root)

    assert {:ok, %{id: id, path: ^path}} =
             Commands
             |> Ash.ActionInput.for_action(:prepare_workspace_checkout, %{path: path},
               actor: context.actor
             )
             |> Ash.run_action()

    assert Store.get(Minions.Workflow.Checkout, id).available
    assert Store.all(Reservation) == []
    assert Store.all(WorkItem) == []

    assert {:error, %{code: "outside_scan_roots"}} =
             Actions.run(
               :prepare_workspace_checkout,
               %{path: Path.dirname(context.root)},
               context.actor
             )
  end

  test "plain folders can be added, refreshed and rescanned without Git", context do
    path = Path.join(context.root, "notes")
    File.mkdir!(path)
    File.write!(Path.join(path, "notes.txt"), "Keep this file")

    assert {:ok, %{id: id, path: ^path}} =
             Commands
             |> Ash.ActionInput.for_action(:add_workspace_checkout, %{path: path},
               actor: context.actor
             )
             |> Ash.run_action()

    checkout = Store.get(Minions.Workflow.Checkout, id)
    assert checkout.kind == "directory"
    assert is_nil(checkout.repository_id)
    assert checkout.available
    assert %{path: ^path, branch: nil} = Minions.LocalGit.Discovery.validate!(checkout)
    assert {:ok, %{}} = Actions.run(:refresh_checkout, %{checkout_id: id})
    assert %{discovered: 0} = Minions.LocalGit.Discovery.scan()
    assert Store.get(Minions.Workflow.Checkout, id).available
    assert File.read!(Path.join(path, "notes.txt")) == "Keep this file"
    refute File.exists?(Path.join(path, ".git"))

    assert {:ok, %{id: ^id}} = Actions.run(:add_workspace_checkout, %{path: path}, context.actor)

    assert {:error, %{code: "repository_required"}} =
             Actions.run(:reserve_existing_checkout, %{
               ticket_id: context.ticket.id,
               checkout_id: id
             })

    File.rm_rf!(path)
    assert {:error, _} = Actions.run(:refresh_checkout, %{checkout_id: id})
    refute Store.get(Minions.Workflow.Checkout, id).available
  end

  test "adding folders rejects paths outside roots and removed checkouts", context do
    assert {:error, %{code: "outside_scan_roots"}} =
             Actions.run(
               :add_workspace_checkout,
               %{path: Path.dirname(context.root)},
               context.actor
             )

    assert {:ok, %{id: id}} =
             Actions.run(:add_workspace_checkout, %{path: context.root}, context.actor)

    Store.update(Store.get(Minions.Workflow.Checkout, id), %{removed_at: Store.now()})

    assert {:error, %{code: "checkout_removed"}} =
             Actions.run(:add_workspace_checkout, %{path: context.root}, context.actor)
  end

  test "checkout RPC commands require authentication", %{root: root} do
    for {action, args} <- [
          browse_workspace_checkout: %{path: root},
          create_workspace_checkout: %{parent: root, name: "unauthorized"},
          prepare_workspace_checkout: %{path: root},
          add_workspace_checkout: %{path: root},
          start_ticket_workspace: %{ticket_id: Ash.UUID.generate(), path: root}
        ] do
      assert {:error, %Ash.Error.Forbidden{}} =
               Ash.ActionInput.for_action(Commands, action, args) |> Ash.run_action()
    end

    refute File.exists?(Path.join(root, "unauthorized"))
  end

  defp checkout(root) do
    path = Path.join(root, "checkout")
    File.mkdir!(path)
    Command.git!(path, ["init", "-b", "main"])

    Command.git!(path, [
      "-c",
      "user.name=Test",
      "-c",
      "user.email=test@example.test",
      "commit",
      "--allow-empty",
      "-m",
      "Initial"
    ])

    Command.git!(path, ["remote", "add", "origin", "https://github.com/example/picker.git"])
    path
  end
end
