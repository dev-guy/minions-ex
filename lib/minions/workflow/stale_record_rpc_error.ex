# An optimistic-lock conflict: someone else saved the record first.
defimpl AshTypescript.Rpc.Error, for: Ash.Error.Changes.StaleRecord do
  @message "Someone else changed this since you loaded it. Reload and try again."

  def to_error(error) do
    %{
      type: "stale_record",
      message: @message,
      short_message: "Changed elsewhere",
      vars: %{},
      fields: [],
      path: error.path || []
    }
  end
end
