defmodule Minions.LinearWorkspaceTest do
  use Minions.DataCase, async: true
  alias Minions.Integrations.Linear
  alias Minions.Workflow.{Actions, Integration, Store}

  setup do
    %{user: Ash.Seed.seed!(Minions.Accounts.User, %{email: "workspace@example.test"})}
  end

  test "saves the slug from a slug or a Linear URL, and clears on blank", %{user: user} do
    assert Linear.workspace() == nil

    for {input, expected} <- [
          {"acme", "acme"},
          {"  Acme-Labs ", "acme-labs"},
          {"https://linear.app/acme/issue/ENG-123/fix-login", "acme"},
          {"linear.app/acme/", "acme"},
          {"", nil}
        ] do
      assert {:ok, %{workspace: ^expected}} =
               Actions.run(:configure_linear_workspace, %{workspace: input}, user)

      assert Linear.workspace() == expected
      assert Minions.linear_workspace() == expected
    end
  end

  test "keeps the integration's OAuth status", %{user: user} do
    Store.create(Integration, %{name: "linear", status: "configured"})
    assert {:ok, _} = Actions.run(:configure_linear_workspace, %{workspace: "acme"}, user)
    assert %{status: "configured", workspace: "acme"} = Store.find(Integration, name: "linear")
  end

  test "rejects values that aren't a workspace slug", %{user: user} do
    Linear.configure_workspace("acme")

    for input <- ["acme corp", "acme/eng", "https://example.com/acme", "-acme"] do
      assert {:error, %{code: "invalid_workspace"}} =
               Actions.run(:configure_linear_workspace, %{workspace: input}, user),
             input
    end

    assert Linear.workspace() == "acme"
  end
end
