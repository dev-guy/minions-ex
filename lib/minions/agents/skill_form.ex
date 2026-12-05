defmodule Minions.Agents.SkillForm do
  @moduledoc "Validates submitted values against a skill's declared fields."
  import Minions.Workflow.Store, only: [fail: 2]
  alias Minions.Agents.SkillTemplate

  @doc "Each visible field's default, with workspace values filled in."
  def defaults(definition, context) do
    Map.new(definition.fields, fn field -> {field.name, default(field, context)} end)
  end

  defp default(%{kind: :boolean, default: default}, _), do: default in ["true", "1"]
  defp default(%{kind: :multiselect, default: nil}, _), do: []

  defp default(%{kind: :multiselect, default: default}, context),
    do: default |> SkillTemplate.render(context) |> String.split(~r/[\s,]+/, trim: true)

  defp default(%{kind: :integer, default: default}, _) do
    case default && Integer.parse(default) do
      {number, ""} -> number
      _ -> nil
    end
  end

  defp default(%{default: nil}, _), do: nil
  defp default(%{default: default}, context), do: SkillTemplate.render(default, context)

  @doc """
  Typed values for every field, keyed by name. Hidden fields are nil and unchecked;
  an empty optional field is nil. `options` holds the options of fields that read
  them from the checkout, keyed by field name; nil means they could not be read.
  """
  def validate!(definition, raw, context, options \\ %{}) do
    raw = if is_map(raw), do: raw, else: %{}
    defaults = defaults(definition, context)

    values =
      Map.new(definition.fields, fn field ->
        {field.name, Map.get(raw, field.name, defaults[field.name])}
      end)

    Map.new(definition.fields, fn field ->
      field = with_options(field, options)
      value = if visible?(field, values), do: cast!(field, values[field.name]), else: nil
      {field.name, value}
    end)
  end

  defp with_options(%{options_from: nil} = field, _options), do: field

  defp with_options(field, options) do
    choices = for option <- Map.get(options, field.name) || [], do: option_struct(option)
    %{field | options: if(Map.get(options, field.name), do: choices, else: nil)}
  end

  defp option_struct(%Minions.Agents.SkillOption{} = option), do: option

  defp option_struct(option),
    do: %Minions.Agents.SkillOption{value: option.value, label: option.label}

  def visible?(%{show_if: nil}, _values), do: true
  def visible?(%{show_if: "!" <> name}, values), do: values[name] != true
  def visible?(%{show_if: name}, values), do: values[name] == true

  defp cast!(%{kind: :boolean} = field, value) do
    unless is_boolean(value), do: invalid!(field, "must be checked or unchecked")
    value
  end

  defp cast!(field, value) when value in [nil, "", []] do
    if field.required, do: invalid!(field, "is required")
    if field.kind == :multiselect, do: [], else: nil
  end

  defp cast!(%{kind: kind, options: nil} = field, _value) when kind in [:select, :multiselect],
    do: invalid!(field, "options could not be loaded; reopen the form to try again")

  defp cast!(%{kind: :select} = field, value) do
    unless Enum.any?(field.options, &(&1.value == value)),
      do: invalid!(field, "has no such option")

    value
  end

  defp cast!(%{kind: :multiselect} = field, values) do
    allowed = Enum.map(field.options, & &1.value)

    unless is_list(values) and Enum.all?(values, &(&1 in allowed)),
      do: invalid!(field, "has an unknown option")

    # Keep the declared order of the options.
    Enum.filter(allowed, &(&1 in values))
  end

  defp cast!(%{kind: :integer} = field, value) do
    number =
      case value do
        number when is_integer(number) -> number
        text when is_binary(text) -> parse_integer(String.trim(text))
        _ -> nil
      end

    cond do
      is_nil(number) ->
        invalid!(field, "must be a whole number")

      is_integer(field.min) and number < field.min ->
        invalid!(field, "must be at least #{field.min}")

      is_integer(field.max) and number > field.max ->
        invalid!(field, "must be at most #{field.max}")

      true ->
        number
    end
  end

  defp cast!(%{kind: kind} = field, value) when kind in [:text, :pattern] do
    unless is_binary(value), do: invalid!(field, "must be text")
    text = String.trim(value)

    cond do
      text == "" ->
        cast!(field, "")

      String.length(text) > 10_000 ->
        invalid!(field, "must be 10,000 characters or fewer")

      not field.multiline and String.contains?(text, ["\n", "\r"]) ->
        invalid!(field, "must be on one line")

      kind == :pattern and not Regex.match?(anchored(field.pattern), text) ->
        invalid!(field, "must match #{field.pattern}")

      true ->
        text
    end
  end

  defp parse_integer(text) do
    case Integer.parse(text) do
      {number, ""} -> number
      _ -> nil
    end
  end

  defp anchored(pattern), do: Regex.compile!("\\A(?:" <> pattern <> ")\\z", "u")

  defp invalid!(field, problem), do: fail("invalid_field", "#{field.label} #{problem}.")
end
