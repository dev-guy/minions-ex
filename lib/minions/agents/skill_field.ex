defmodule Minions.Agents.SkillField do
  @moduledoc """
  A declarative form field of a skill. `Minions.Agents.SkillForm` validates submitted
  values against it, and its name is a placeholder in the skill's template.
  """
  use Ash.Resource, data_layer: :embedded, extensions: [AshTypescript.Resource]

  @kinds [:boolean, :select, :multiselect, :integer, :text, :pattern]
  def kinds, do: @kinds

  typescript do
    type_name "SkillField"
  end

  attributes do
    attribute :name, :string,
      public?: true,
      allow_nil?: false,
      constraints: [match: ~r/^[a-z][a-z0-9_-]{0,39}$/]

    attribute :label, :string, public?: true, allow_nil?: false, constraints: [max_length: 120]
    attribute :kind, :atom, public?: true, allow_nil?: false, constraints: [one_of: @kinds]
    attribute :required, :boolean, public?: true, allow_nil?: false, default: false
    attribute :options, {:array, Minions.Agents.SkillOption}, public?: true, default: []

    # Reads a choice field's options from the checkout when the form opens, instead
    # of the fixed `options`.
    attribute :options_from, :atom,
      public?: true,
      constraints: [one_of: Minions.Agents.SkillContext.option_sources()]

    attribute :pattern, :string, public?: true, constraints: [max_length: 1000, trim?: false]
    attribute :min, :integer, public?: true
    attribute :max, :integer, public?: true
    attribute :multiline, :boolean, public?: true, allow_nil?: false, default: false
    attribute :default, :string, public?: true, constraints: [max_length: 10_000, trim?: false]

    attribute :show_if, :string,
      public?: true,
      constraints: [match: ~r/^!?[a-z][a-z0-9_-]{0,39}$/]

    attribute :help, :string, public?: true, constraints: [max_length: 500]
    attribute :placeholder, :string, public?: true, constraints: [max_length: 200]
  end
end
