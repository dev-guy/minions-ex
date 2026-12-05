defmodule Minions.Accounts.AdminSeed do
  @moduledoc "Creates the bootstrap administrator once; plaintext exists only in the seed result."
  alias Minions.Accounts.User

  def run do
    Minions.Repo.transaction(fn ->
      # Serialize concurrent seeds so exactly one caller receives the initial password.
      Minions.Repo.query!("SELECT pg_advisory_xact_lock(738291045)")

      case Ash.get(User, %{username: "admin"}, authorize?: false, not_found_error?: false) do
        {:ok, nil} ->
          password = :crypto.strong_rand_bytes(24) |> Base.url_encode64(padding: false)

          User
          |> Ash.Changeset.for_create(
            :create_user,
            %{username: "admin", password: password, admin: true},
            authorize?: false
          )
          |> Ash.create!()

          {:created, password}

        {:ok, %{admin: true}} ->
          :already_seeded

        {:ok, _user} ->
          Minions.Repo.rollback(:admin_username_taken)

        {:error, error} ->
          Minions.Repo.rollback(error)
      end
    end)
  end
end
