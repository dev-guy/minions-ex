defmodule Minions.Agents.Harness do
  @moduledoc "Codex and Claude are harnesses, not models; each runs only its vendor's models."
  import Minions.Workflow.Store
  alias Minions.Workflow.{Model, ModelVendor}

  @vendors %{"codex" => "OpenAI", "claude" => "Anthropic"}

  def vendor(harness), do: Map.fetch!(@vendors, harness)

  # Settings profiles are named after their harness: "claude_*" runs Claude.
  def for_profile("claude" <> _), do: "claude"
  def for_profile(_profile), do: "codex"

  # Call inside a workflow transaction so concurrent launches cannot race the unique name.
  def remember_model!(name, harness) do
    unless find(Model, name: name) do
      vendor = find(ModelVendor, name: vendor(harness))
      create(Model, %{name: name, vendor_id: vendor.id})
    end

    :ok
  end
end
