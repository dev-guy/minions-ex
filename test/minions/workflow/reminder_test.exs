defmodule Minions.Workflow.ReminderTest do
  use Minions.DataCase, async: true

  alias Minions.Workflow.Reminder

  setup do
    %{
      user: Ash.Seed.seed!(Minions.Accounts.User, %{username: "owner"}),
      other: Ash.Seed.seed!(Minions.Accounts.User, %{username: "other"})
    }
  end

  defp from_now(seconds), do: DateTime.add(DateTime.utc_now(), seconds, :second)

  defp create(attrs, actor), do: Ash.create(Reminder, attrs, actor: actor)

  defp list(actor), do: Reminder |> Ash.Query.for_read(:list) |> Ash.read!(actor: actor)

  test "reminders are listed soonest first and only to their owner", %{user: user, other: other} do
    {:ok, later} = create(%{message: " Later ", due_at: from_now(600)}, user)
    {:ok, sooner} = create(%{message: "Sooner", due_at: from_now(60)}, user)
    {:ok, _} = create(%{message: "Theirs", due_at: from_now(60)}, other)

    assert later.message == "Later"
    assert Enum.map(list(user), & &1.id) == [sooner.id, later.id]
    assert [%{message: "Theirs"}] = list(other)
  end

  test "a reminder must be due in the future and have a message", %{user: user} do
    assert {:error, error} = create(%{message: "Past", due_at: from_now(-1)}, user)
    assert Exception.message(error) =~ "must be in the future"
    assert {:error, _} = create(%{message: "  ", due_at: from_now(60)}, user)
    assert {:error, _} = create(%{message: "No owner", due_at: from_now(60)}, nil)
  end

  test "snoozing moves the due time forward", %{user: user, other: other} do
    {:ok, reminder} = create(%{message: "Snooze me", due_at: from_now(60)}, user)
    due_at = from_now(900)

    assert {:ok, snoozed} =
             Ash.update(reminder, %{due_at: due_at}, action: :snooze, actor: user)

    assert DateTime.compare(snoozed.due_at, due_at) == :eq

    assert {:error, _} =
             Ash.update(reminder, %{due_at: from_now(-1)}, action: :snooze, actor: user)

    assert {:error, %Ash.Error.Forbidden{}} =
             Ash.update(reminder, %{due_at: due_at}, action: :snooze, actor: other)
  end

  test "dismissing deletes the reminder, and only its owner can", %{user: user, other: other} do
    {:ok, reminder} = create(%{message: "Dismiss me", due_at: from_now(60)}, user)

    assert {:error, %Ash.Error.Forbidden{}} = Ash.destroy(reminder, actor: other)
    assert :ok = Ash.destroy(reminder, actor: user)
    assert list(user) == []
  end
end
