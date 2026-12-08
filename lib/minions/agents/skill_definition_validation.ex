defmodule Minions.Agents.SkillDefinitionValidation do
  @moduledoc "Checks a skill's fields and template agree before it is saved."
  use Ash.Resource.Validation
  alias Minions.Agents.{SkillContext, SkillTemplate}

  @impl true
  def validate(changeset, _opts, _context) do
    fields = Ash.Changeset.get_attribute(changeset, :fields) || []
    template = Ash.Changeset.get_attribute(changeset, :template) || ""
    prompts = Ash.Changeset.get_attribute(changeset, :sample_prompts) || []

    with :ok <- key(Ash.Changeset.get_attribute(changeset, :key)),
         :ok <- harnesses(Ash.Changeset.get_attribute(changeset, :harnesses) || []),
         :ok <- unique_names(fields),
         :ok <- each(fields, &field(&1, fields)),
         :ok <- template(template, Enum.map(fields, & &1.name)),
         :ok <- each(prompts, &sample_prompt/1) do
      :ok
    else
      {:error, field, message} -> {:error, field: field, message: message}
    end
  end

  # The key names the skill's settings profile; these profiles are built in.
  defp key(key) when key in ~w(plain review_check),
    do: {:error, :key, "#{key} is reserved for a built-in action."}

  defp key(_), do: :ok

  defp harnesses(keys) do
    case Enum.find(keys, &is_nil(Minions.Agents.Harnesses.get(&1))) do
      nil -> :ok
      key -> {:error, :harnesses, "There is no harness named #{key}."}
    end
  end

  defp unique_names(fields) do
    reserved = Enum.find(fields, &(&1.name in SkillContext.keys()))

    if reserved,
      do: {:error, :fields, "#{reserved.name} is a workspace value; name the field differently."},
      else: duplicates(fields)
  end

  defp duplicates(fields) do
    case fields |> Enum.frequencies_by(& &1.name) |> Enum.find(fn {_, n} -> n > 1 end) do
      nil -> :ok
      {name, _} -> {:error, :fields, "Two fields are named #{name}."}
    end
  end

  defp each(fields, check), do: Enum.find_value(fields, :ok, &with(:ok <- check.(&1), do: nil))

  defp field(field, fields) do
    cond do
      field.options_from && field.kind not in [:select, :multiselect] ->
        {:error, :fields, "Only a choice field can read its options from the checkout."}

      field.options_from && field.options not in [nil, []] ->
        {:error, :fields,
         "#{field.label} reads its options from the checkout; remove its fixed options."}

      field.kind in [:select, :multiselect] and is_nil(field.options_from) and
          field.options in [nil, []] ->
        {:error, :fields, "#{field.label} needs at least one option."}

      field.kind in [:select, :multiselect] and duplicate_option?(field.options || []) ->
        {:error, :fields, "#{field.label} has two options with the same value."}

      field.kind == :pattern and field.pattern in [nil, ""] ->
        {:error, :fields, "#{field.label} needs a regular expression."}

      field.pattern not in [nil, ""] and match?({:error, _}, Regex.compile(field.pattern)) ->
        {:error, :fields, "#{field.label} has an invalid regular expression."}

      is_integer(field.min) and is_integer(field.max) and field.min > field.max ->
        {:error, :fields, "#{field.label} has a minimum above its maximum."}

      true ->
        with :ok <- show_if(field, fields), do: default(field)
    end
  end

  defp duplicate_option?(options),
    do: length(Enum.uniq_by(options, & &1.value)) != length(options)

  defp show_if(%{show_if: nil}, _fields), do: :ok

  defp show_if(field, fields) do
    name = String.trim_leading(field.show_if, "!")

    case Enum.find(fields, &(&1.name == name)) do
      %{kind: :boolean, name: other} when other != field.name ->
        :ok

      _ ->
        {:error, :fields, "#{field.label} can only depend on another checkbox field."}
    end
  end

  # Defaults may refer to the workspace, but not to other fields.
  defp default(%{default: nil}), do: :ok

  defp default(field) do
    case SkillTemplate.parse(field.default) do
      {:ok, nodes} ->
        case SkillTemplate.names(nodes) -- SkillContext.keys() do
          [] -> :ok
          [name | _] -> {:error, :fields, "#{field.label}'s default refers to unknown #{name}."}
        end

      {:error, message} ->
        {:error, :fields, "#{field.label}'s default: #{message}"}
    end
  end

  defp sample_prompt(prompt) do
    case Jason.decode(prompt) do
      {:ok, %{"ops" => ops}} when is_list(ops) and ops != [] -> :ok
      _ -> {:error, :sample_prompts, "A sample prompt is not a rich-text document."}
    end
  end

  defp template(template, names) do
    case SkillTemplate.parse(template) do
      {:ok, nodes} ->
        case SkillTemplate.names(nodes) -- (names ++ SkillContext.keys()) do
          [] ->
            :ok

          [name | _] ->
            {:error, :template, "{{#{name}}} is neither a field nor a workspace value."}
        end

      {:error, message} ->
        {:error, :template, message}
    end
  end
end
