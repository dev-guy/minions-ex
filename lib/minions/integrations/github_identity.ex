defmodule Minions.Integrations.GitHubIdentity do
  @moduledoc """
  Which `gh` account acts for a work item, directory or repository, and the
  environment that makes `gh` and Git's gh credential helper act as it.

  A work item's own identity wins, then its repository's default. Without either,
  commands use gh's active account. Tokens are passed as `GH_TOKEN` per command, so
  concurrent work never switches the account other processes use.
  """
  import Minions.Workflow.Store
  alias Minions.LocalGit.Command
  alias Minions.Workflow.{Repository, Reservation, WorkingDirectory, WorkItem}

  @host "github.com"

  @doc "The gh accounts logged in to github.com, with the active one marked."
  def accounts do
    case gh(["auth", "status", "--hostname", @host, "--json", "hosts"]) do
      {output, status} when status in [0, 1] ->
        case Jason.decode(output) do
          {:ok, %{"hosts" => hosts}} ->
            for account <- Map.get(hosts, @host, []),
                account["state"] == "success",
                do: %{login: account["login"], active: account["active"] == true}

          _ ->
            fail("github_accounts", "Could not read gh accounts. Run gh auth status.")
        end

      _ ->
        fail("github_accounts", "Could not read gh accounts. Run gh auth status.")
    end
  end

  def validate!(nil), do: nil

  def validate!(login) when is_binary(login) do
    if login in Enum.map(accounts(), & &1.login),
      do: login,
      else: fail("unknown_identity", "gh is not logged in as #{login}. Run gh auth login.")
  end

  def login(%WorkItem{github_login: login}) when is_binary(login), do: login
  def login(%WorkItem{repository_id: id}), do: login(get(Repository, id))
  def login(%Repository{github_login: login}), do: login

  # A directory acts for the work item reserved in it, else for its repository.
  def login(%WorkingDirectory{} = directory) do
    case find(Reservation, directory_id: directory.id, released_at: nil) do
      %{work_item_id: id} ->
        login(get(WorkItem, id))

      nil when is_binary(directory.repository_id) ->
        login(get(Repository, directory.repository_id))

      nil ->
        nil
    end
  end

  def login(nil), do: nil

  @doc "The environment for a command acting for `subject`, or for a login."
  def env(nil), do: []

  def env(login) when is_binary(login) do
    case gh(["auth", "token", "--hostname", @host, "--user", login]) do
      {token, 0} when token != "" ->
        [{"GH_TOKEN", token} | git_credentials()]

      _ ->
        fail(
          "github_identity",
          "Could not get a token for gh account #{login}. Run gh auth login for it."
        )
    end
  end

  def env(subject), do: env(login(subject))

  # Git, including git run by agents and their skills, asks gh for HTTPS credentials,
  # and gh answers with GH_TOKEN. The empty helper drops inherited helpers such as
  # Git Credential Manager, which would otherwise answer first as another account.
  # SSH remotes are unaffected: they authenticate with SSH keys.
  defp git_credentials do
    [
      {"GIT_CONFIG_COUNT", "2"},
      {"GIT_CONFIG_KEY_0", "credential.helper"},
      {"GIT_CONFIG_VALUE_0", ""},
      {"GIT_CONFIG_KEY_1", "credential.helper"},
      {"GIT_CONFIG_VALUE_1", "!gh auth git-credential"}
    ]
  end

  defp gh(args) do
    runner = Application.get_env(:minions, :github_identity_command, &Command.run/3)
    runner.("gh", args, stderr_to_stdout: false)
  end
end
