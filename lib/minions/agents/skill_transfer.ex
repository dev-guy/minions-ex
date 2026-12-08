defmodule Minions.Agents.SkillTransfer do
  @moduledoc """
  Moves skill definitions between installations as one JSON document. An import is
  all or nothing: it adds new skills and overwrites only the existing skills the user
  chose; it leaves every other existing skill as it is.
  """
  import Minions.Workflow.Store
  alias Minions.Agents.SkillDefinition

  @format "minions-skills"
  @version 1
  @max_skills 200
  @attributes ~w(key label description skill template fields requires branch_not sample_prompts harnesses enabled)
  # Imported skills replace every attribute the file leaves out with its default.
  @defaults %{
    "description" => "",
    "template" => "",
    "fields" => [],
    "requires" => [],
    "branch_not" => [],
    "sample_prompts" => [],
    "harnesses" => [],
    "enabled" => true
  }

  def execute("export_skills", params) do
    %{json: params |> Map.get("keys") |> export() |> Jason.encode!(pretty: true)}
  end

  def execute("inspect_skill_import", params) do
    existing = existing_keys()

    skills =
      for skill <- params |> Map.get("json") |> parse!() do
        %{key: skill["key"], label: skill["label"], exists: skill["key"] in existing}
      end

    %{skills: skills}
  end

  def execute("import_skills", params) do
    overwrite = Map.get(params, "overwrite", [])

    unless is_list(overwrite) and Enum.all?(overwrite, &is_binary/1),
      do: fail("invalid_import", "Choose which skills to overwrite.")

    params |> Map.get("json") |> import!(overwrite)
  end

  @doc "The export document of the given skills, in the order they are listed."
  def export(keys) when is_list(keys) and keys != [] do
    unless Enum.all?(keys, &is_binary/1), do: fail("invalid_export", "Choose skills to export.")
    skills = SkillDefinition |> Ash.read!(action: :list) |> Enum.filter(&(&1.key in keys))

    if length(skills) != length(Enum.uniq(keys)),
      do: fail("unknown_skill", "A chosen skill no longer exists.")

    Jason.OrderedObject.new(
      format: @format,
      version: @version,
      skills: Enum.map(skills, &encode/1)
    )
  end

  def export(_), do: fail("invalid_export", "Choose skills to export.")

  @doc """
  Imports a document, overwriting only existing skills whose keys are in `overwrite`.
  Returns the keys it created, updated and skipped.
  """
  def import!(json, overwrite) do
    skills = parse!(json)

    case transaction(fn ->
           existing = Map.new(Ash.read!(SkillDefinition), &{&1.key, &1})
           next = existing |> Map.values() |> Enum.map(& &1.position) |> Enum.max(fn -> -1 end)

           {result, _} =
             Enum.reduce(skills, {%{created: [], updated: [], skipped: []}, next + 1}, fn
               skill, {result, position} ->
                 attrs = Map.merge(@defaults, skill)

                 case existing[skill["key"]] do
                   nil ->
                     save!(skill["key"], fn ->
                       Ash.create!(SkillDefinition, Map.put(attrs, "position", position))
                     end)

                     {add(result, :created, skill["key"]), position + 1}

                   record ->
                     if skill["key"] in overwrite do
                       save!(skill["key"], fn -> Ash.update!(record, attrs) end)
                       {add(result, :updated, skill["key"]), position}
                     else
                       {add(result, :skipped, skill["key"]), position}
                     end
                 end
             end)

           Map.new(result, fn {kind, keys} -> {kind, Enum.reverse(keys)} end)
         end) do
      {:ok, result} -> result
      {:error, error} -> raise error
    end
  end

  defp add(result, kind, key), do: Map.update!(result, kind, &[key | &1])

  # Name the skill whose definition is invalid, since a file can hold many.
  defp save!(key, fun) do
    fun.()
  rescue
    error in Ash.Error.Invalid ->
      details = error.errors |> Enum.map(&Exception.message/1) |> Enum.uniq() |> Enum.join(" ")
      fail("invalid_skill", "Skill #{key} is invalid: #{details}")
  end

  defp existing_keys, do: SkillDefinition |> Ash.read!() |> MapSet.new(& &1.key)

  defp parse!(json) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, %{"format" => @format, "version" => @version, "skills" => skills}}
      when is_list(skills) and skills != [] and length(skills) <= @max_skills ->
        Enum.map(skills, &skill!/1) |> unique!()

      {:ok, %{"format" => @format, "version" => version}} when version != @version ->
        fail("invalid_import", "This file uses an unsupported skills format version.")

      {:ok, %{"format" => @format}} ->
        fail("invalid_import", "This file must list between 1 and #{@max_skills} skills.")

      {:ok, _} ->
        fail("invalid_import", "This file is not a skills export from the application.")

      {:error, _} ->
        fail("invalid_import", "This file is not valid JSON.")
    end
  end

  defp parse!(_), do: fail("invalid_import", "Choose a skills file to import.")

  defp skill!(%{"key" => key} = skill) when is_binary(key) do
    case Map.keys(skill) -- @attributes do
      [] ->
        skill

      unknown ->
        fail("invalid_import", "Skill #{key} has unknown settings: #{Enum.join(unknown, ", ")}.")
    end
  end

  defp skill!(_), do: fail("invalid_import", "Every skill in the file needs a key.")

  defp unique!(skills) do
    keys = Enum.map(skills, & &1["key"])

    case keys -- Enum.uniq(keys) do
      [] -> skills
      [key | _] -> fail("invalid_import", "Skill #{key} appears more than once in this file.")
    end
  end

  # Keys keep a fixed, readable order so exports diff cleanly.
  defp encode(definition) do
    Jason.OrderedObject.new(
      for name <-
            ~w(key label description skill template fields requires branch_not sample_prompts harnesses enabled)a do
        value =
          if name == :fields,
            do: Enum.map(definition.fields, &encode_field/1),
            else: Map.fetch!(definition, name)

        {name, value}
      end
    )
  end

  # Unset settings and unchecked flags are left out; they default when imported.
  defp encode_field(field) do
    Minions.Agents.SkillField
    |> Ash.Resource.Info.public_attributes()
    |> Enum.map(&{&1.name, encode_value(&1.name, Map.fetch!(field, &1.name))})
    |> Enum.reject(fn {_, value} -> value in [nil, false] end)
    |> Jason.OrderedObject.new()
  end

  defp encode_value(:options, options) when options in [nil, []], do: nil

  defp encode_value(:options, options),
    do: Enum.map(options, &Jason.OrderedObject.new(value: &1.value, label: &1.label))

  defp encode_value(_, value), do: value
end
