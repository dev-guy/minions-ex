defmodule Minions.Agents.SkillOption do
  @moduledoc "One choice of a select or multiselect skill field."
  use Ash.Resource, data_layer: :embedded, extensions: [AshTypescript.Resource]

  typescript do
    type_name "SkillOption"
  end

  attributes do
    attribute :value, :string, public?: true, allow_nil?: false, constraints: [max_length: 200]
    attribute :label, :string, public?: true, allow_nil?: false, constraints: [max_length: 200]
  end
end
