defmodule Minions.Workflow.Error do
  use Splode.Error, fields: [:code, :detail, :output], class: :invalid
  def message(error), do: error.detail
end

defimpl AshTypescript.Rpc.Error, for: Minions.Workflow.Error do
  def to_error(error) do
    %{
      type: error.code,
      message: error.detail,
      short_message: error.detail,
      vars: %{},
      fields: [],
      path: []
    }
  end
end
