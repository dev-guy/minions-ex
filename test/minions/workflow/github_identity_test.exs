defmodule Minions.Integrations.GitHubIdentityTest do
  use Minions.DataCase, async: false
  alias Minions.Integrations.{GitHub, GitHubIdentity}
  alias Minions.LocalGit.Command

  alias Minions.Workflow.{
    Actions,
    Repository,
    Reservation,
    Store,
    Ticket,
    WorkingDirectory,
    WorkItem
  }

  @accounts Jason.encode!(%{
              hosts: %{
                "github.com" => [
                  %{login: "alice", active: true, state: "success"},
                  %{login: "bob", active: false, state: "success"},
                  %{login: "gone", active: false, state: "error"}
                ]
              }
            })

  setup do
    saved =
      for key <- [:github_identity_command, :github_command],
          do: {key, Application.fetch_env(:minions, key)}

    on_exit(fn ->
      for {key, value} <- saved do
        case value do
          {:ok, value} -> Application.put_env(:minions, key, value)
          :error -> Application.delete_env(:minions, key)
        end
      end
    end)

    Application.put_env(:minions, :github_identity_command, fn
      "gh", ["auth", "status" | _], _ ->
        {@accounts, 0}

      "gh", ["auth", "token", "--hostname", "github.com", "--user", login], _ ->
        {"token-" <> login, 0}
    end)

    ticket =
      Store.create(Ticket, %{linear_id: Ash.UUID.generate(), identifier: "PROJ-7", title: "Id"})

    repo =
      Store.create(Repository, %{
        name: "example/app",
        remote: "https://github.com/example/app.git"
      })

    item =
      Store.create(WorkItem, %{ticket_id: ticket.id, repository_id: repo.id, branch: "PROJ-7"})

    %{repo: repo, item: item}
  end

  test "lists only working gh accounts" do
    assert GitHubIdentity.accounts() == [
             %{login: "alice", active: true},
             %{login: "bob", active: false}
           ]
  end

  test "a work item's identity wins, then its repository's, then gh's active account",
       %{repo: repo, item: item} do
    assert GitHubIdentity.login(item) == nil
    assert GitHubIdentity.env(item) == []

    repo = Store.update(repo, %{github_login: "alice"})
    assert GitHubIdentity.login(Store.get(WorkItem, item.id)) == "alice"

    item = Store.update(item, %{github_login: "bob"})
    assert GitHubIdentity.login(item) == "bob"

    directory =
      Store.create(WorkingDirectory, %{
        path: "/tmp/identity",
        kind: "clone",
        repository_id: repo.id,
        branch: "main"
      })

    assert GitHubIdentity.login(directory) == "alice"
    Store.create(Reservation, %{work_item_id: item.id, directory_id: directory.id})
    assert GitHubIdentity.login(directory) == "bob"

    env = Map.new(GitHubIdentity.env(item))
    assert env["GH_TOKEN"] == "token-bob"
    assert env["GIT_CONFIG_VALUE_0"] == ""
    assert env["GIT_CONFIG_VALUE_1"] == "!gh auth git-credential"
  end

  test "identities are validated against gh's accounts and can be cleared",
       %{repo: repo, item: item} do
    assert {:error, %{code: "unknown_identity"}} =
             Actions.run(:set_github_identity, %{repository_id: repo.id, github_login: "gone"})

    assert {:ok, _} =
             Actions.run(:set_github_identity, %{repository_id: repo.id, github_login: "alice"})

    assert {:ok, _} =
             Actions.run(:set_github_identity, %{work_item_id: item.id, github_login: "bob"})

    assert Store.get(Repository, repo.id).github_login == "alice"
    assert Store.get(WorkItem, item.id).github_login == "bob"

    assert {:ok, _} =
             Actions.run(:set_github_identity, %{work_item_id: item.id, github_login: ""})

    assert Store.get(WorkItem, item.id).github_login == nil
  end

  test "GitHub sync calls gh as each work item's identity", %{item: item} do
    Store.update(item, %{github_login: "bob"})
    owner = self()

    Application.put_env(:minions, :github_command, fn "gh", args, opts ->
      send(owner, {:gh, hd(args), Map.new(Keyword.get(opts, :env, []))["GH_TOKEN"]})
      if hd(args) == "auth", do: {"", 0}, else: {"[]", 0}
    end)

    assert %{failed: 0} = GitHub.sync()
    assert_received {:gh, "auth", nil}
    assert_received {:gh, "pr", "token-bob"}
  end

  test "commands receive variables whose value is empty" do
    assert {"set:", 0} =
             Command.run("sh", ["-c", ~s(printf "set:%s" "${EMPTY_VALUE-unset}")],
               env: [{"EMPTY_VALUE", ""}]
             )
  end
end
