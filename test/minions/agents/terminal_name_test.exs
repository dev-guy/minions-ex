defmodule Minions.Agents.TerminalNameTest do
  use ExUnit.Case, async: true
  alias Minions.Agents.TerminalName

  test "generated names avoid case-insensitive duplicates without exhausting the word pool" do
    names =
      Enum.reduce(1..260, [], fn _, existing ->
        name = TerminalName.generate(Enum.map(existing, &String.downcase/1))
        refute String.downcase(name) in Enum.map(existing, &String.downcase/1)
        assert name =~ ~r/^[A-Z][a-z]+ [A-Z][a-z]+$/
        [name | existing]
      end)

    assert length(Enum.uniq(names)) == 260
  end
end
