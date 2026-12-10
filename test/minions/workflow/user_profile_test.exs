defmodule Minions.UserProfileTest do
  use Minions.DataCase, async: false

  test "terminal preferences persist per user and only their owner can change them" do
    alice = Ash.Seed.seed!(Minions.Accounts.User, %{email: "terminal-alice@example.test"})
    bob = Ash.Seed.seed!(Minions.Accounts.User, %{email: "terminal-bob@example.test"})

    assert alice.terminal_font_family == "MesloLGS NF"
    assert alice.terminal_font_size == 13

    assert {:ok, %{font_family: "Menlo", font_size: 18}} =
             save_terminal_settings(alice, "Menlo", 18)

    saved = Ash.get!(Minions.Accounts.User, alice.id, authorize?: false)
    assert saved.terminal_font_family == "Menlo"
    assert saved.terminal_font_size == 18

    assert {:ok, %{terminal_settings: %{font_family: "Menlo", font_size: 18}}} =
             Minions.Workflow.Actions.run(:user_session, %{}, saved)

    assert {:ok, %{terminal_settings: %{font_family: "MesloLGS NF", font_size: 13}}} =
             Minions.Workflow.Actions.run(:user_session, %{}, bob)

    assert {:error, _} =
             Ash.update(saved, %{terminal_font_size: 20},
               action: :update_terminal_settings,
               actor: bob
             )

    assert {:error, _} = save_terminal_settings(nil, "Menlo", 18)
    assert Ash.get!(Minions.Accounts.User, alice.id, authorize?: false).terminal_font_size == 18
  end

  test "terminal preferences accept custom font families and reject invalid values" do
    user = Ash.Seed.seed!(Minions.Accounts.User, %{email: "terminal-validation@example.test"})

    for family <- ["MesloLGS NF", "JetBrainsMono Nerd Font", "Custom Mono"] do
      assert {:ok, %{font_family: ^family}} = save_terminal_settings(user, family, 13)
    end

    for {family, size} <- [
          {"bad\"font", 13},
          {String.duplicate("a", 81), 13},
          {"", 13},
          {"Menlo", 9},
          {"Menlo", 33},
          {"Menlo", nil}
        ] do
      assert {:error, _} = save_terminal_settings(user, family, size)
    end

    for size <- [10, 32] do
      assert {:ok, %{font_size: ^size}} = save_terminal_settings(user, "Courier New", size)
    end
  end

  defp save_terminal_settings(actor, family, size) do
    Minions.Workflow.Commands
    |> Ash.ActionInput.for_action(
      :update_terminal_settings,
      %{terminal_font_family: family, terminal_font_size: size},
      actor: actor
    )
    |> Ash.run_action()
  end

  test "users can save their own names but cannot change another account" do
    alice = Ash.Seed.seed!(Minions.Accounts.User, %{email: "alice@example.test"})
    bob = Ash.Seed.seed!(Minions.Accounts.User, %{email: "bob@example.test"})

    assert {:ok, %{first_name: "Alice", last_name: "Example"}} =
             Minions.Workflow.Commands
             |> Ash.ActionInput.for_action(
               :update_user_profile,
               %{first_name: " Alice ", last_name: " Example "},
               actor: alice
             )
             |> Ash.run_action()

    saved = Ash.get!(Minions.Accounts.User, alice.id, authorize?: false)
    assert saved.first_name == "Alice"
    assert saved.last_name == "Example"

    assert {:error, _} =
             Ash.update(saved, %{first_name: "Wrong"}, action: :update_profile, actor: bob)

    assert {:error, _} =
             Minions.Workflow.Commands
             |> Ash.ActionInput.for_action(
               :update_user_profile,
               %{first_name: "", last_name: "Example"},
               actor: alice
             )
             |> Ash.run_action()
  end

  defp save_idle(user, minutes) do
    Minions.Workflow.Commands
    |> Ash.ActionInput.for_action(
      :update_user_profile,
      %{first_name: "Alice", last_name: "Example", idle_timeout_minutes: minutes},
      actor: user
    )
    |> Ash.run_action()
  end

  defp set_limits(actor, default, max) do
    Minions.Workflow.Commands
    |> Ash.ActionInput.for_action(
      :update_session_settings,
      %{default_idle_minutes: default, max_idle_minutes: max},
      actor: actor
    )
    |> Ash.run_action()
  end

  test "users choose an idle timeout up to the system maximum, or the default" do
    alice = Ash.Seed.seed!(Minions.Accounts.User, %{email: "idle-alice@example.test"})
    reload = fn -> Ash.get!(Minions.Accounts.User, alice.id, authorize?: false) end

    # No choice yet: the system default (30 minutes) applies.
    assert Minions.Workflow.SessionSettings.idle_minutes(alice) == 30

    assert {:ok, %{idle_timeout_minutes: 120, idle_effective_minutes: 120}} =
             save_idle(alice, 120)

    assert reload.().idle_timeout_minutes == 120

    # Longer than the maximum (120 by default) is refused.
    assert {:error, _} = save_idle(alice, 240)

    # Choosing the default clears the user's own value.
    assert {:ok, %{idle_timeout_minutes: nil, idle_effective_minutes: 30}} =
             save_idle(alice, nil)
  end

  test "the idle timeout can be saved on its own, leaving the name alone" do
    alice =
      Ash.Seed.seed!(Minions.Accounts.User, %{
        email: "idle-only@example.test",
        first_name: "Alice",
        last_name: "Example"
      })

    save = fn minutes ->
      Minions.Workflow.Commands
      |> Ash.ActionInput.for_action(:update_idle_timeout, %{idle_timeout_minutes: minutes},
        actor: alice
      )
      |> Ash.run_action()
    end

    assert {:ok, %{first_name: "Alice", idle_timeout_minutes: 60, idle_effective_minutes: 60}} =
             save.(60)

    assert {:error, _} = save.(240)

    assert {:ok, %{idle_timeout_minutes: nil, idle_effective_minutes: 30}} = save.(nil)
  end

  test "only administrators change the limits, and a lower maximum caps choices" do
    admin = Ash.Seed.seed!(Minions.Accounts.User, %{email: "admin@example.test", admin: true})

    user =
      Ash.Seed.seed!(Minions.Accounts.User, %{
        email: "long@example.test",
        idle_timeout_minutes: 120
      })

    assert {:error, _} = set_limits(user, 60, 240)
    assert {:error, _} = set_limits(admin, 90, 60)

    assert {:ok, %{default_idle_minutes: 60, max_idle_minutes: 90}} =
             set_limits(admin, 60, 90)

    assert Minions.Workflow.SessionSettings.idle_minutes(user) == 90
    assert Minions.Workflow.SessionSettings.idle_minutes(%{idle_timeout_minutes: nil}) == 60
  end
end
