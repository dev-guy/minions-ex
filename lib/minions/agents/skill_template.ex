defmodule Minions.Agents.SkillTemplate do
  @moduledoc """
  A skill's argument template, a small Mustache subset:

    * `{{name}}` inserts a value as text. Lists join with spaces.
    * `{{name|json}}` inserts a value as JSON.
    * `{{name|filter}}` transforms a value first; filters chain left to right, and
      `json` must come last. `strip_v` removes a leading `v`, and `bump_major`,
      `bump_minor` and `bump_patch` return the next semantic version, keeping a
      leading `v`. A value that is not a version becomes empty.
    * `{{#name}}…{{/name}}` keeps its content when the value is set, and
      `{{^name}}…{{/name}}` when it is not.

  Names are field names or context keys such as `ticket.identifier` or
  `release.latest.tag`. The rendered
  arguments stay on one line, because the terminal submits the invocation as one line.
  """

  @tag ~r/\{\{([#^\/]?)([a-z][a-z0-9_-]*(?:\.[a-z][a-z0-9_-]*)*)((?:\|[a-z][a-z0-9_]*)*)\}\}/
  @filters ~w(json strip_v bump_major bump_minor bump_patch)
  @version ~r/^(v?)(\d+)\.(\d+)\.(\d+)(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$/

  def filters, do: @filters

  def parse(template) when is_binary(template) do
    @tag
    |> Regex.split(template, include_captures: true)
    |> Enum.reduce_while({[], []}, &parse_part/2)
    |> case do
      {:error, message} -> {:error, message}
      {nodes, []} -> {:ok, Enum.reverse(nodes)}
      {_, [{name, _, _} | _]} -> {:error, "Close the {{##{name}}} section."}
    end
  end

  defp parse_part("", acc), do: {:cont, acc}

  defp parse_part(part, {nodes, stack}) do
    case Regex.run(@tag, part) do
      [^part, "", name | filters] ->
        var(name, filters, nodes, stack)

      [^part, _, _, "|" <> _] ->
        {:halt, {:error, "Only a {{name}} placeholder can use filters."}}

      [^part, open, name | _] when open in ["#", "^"] ->
        {:cont, {[], [{name, open, nodes} | stack]}}

      [^part, "/", name | _] ->
        close(name, nodes, stack)

      _ ->
        text(part, nodes, stack)
    end
  end

  defp var(name, filters, nodes, stack) do
    filters = filters |> Enum.join() |> String.split("|", trim: true)

    cond do
      unknown = Enum.find(filters, &(&1 not in @filters)) ->
        {:halt, {:error, "Unknown filter #{unknown}. Use #{Enum.join(@filters, ", ")}."}}

      "json" in Enum.drop(filters, -1) ->
        {:halt, {:error, "The json filter must come last."}}

      true ->
        {:cont, {[{:var, name, filters} | nodes], stack}}
    end
  end

  defp text(part, nodes, stack) do
    if String.contains?(part, "{{"),
      do:
        {:halt,
         {:error,
          "Placeholders look like {{name}}, {{name|filter}}, {{#name}}, {{^name}} or {{/name}}."}},
      else: {:cont, {[{:text, part} | nodes], stack}}
  end

  defp close(name, children, [{name, open, nodes} | stack]),
    do: {:cont, {[{:section, name, open == "^", Enum.reverse(children)} | nodes], stack}}

  defp close(name, _children, _stack),
    do: {:halt, {:error, "{{/#{name}}} closes a section that is not open."}}

  @doc "Every name a template references."
  def names(nodes) do
    Enum.flat_map(nodes, fn
      {:text, _} -> []
      {:var, name, _} -> [name]
      {:section, name, _, children} -> [name | names(children)]
    end)
    |> Enum.uniq()
  end

  @doc "Renders a template with values keyed by field name or context key."
  def render(template, values) when is_binary(template) do
    {:ok, nodes} = parse(template)
    nodes |> render_nodes(values) |> String.trim()
  end

  defp render_nodes(nodes, values) do
    Enum.map_join(nodes, fn
      {:text, text} ->
        text

      {:var, name, filters} ->
        {json, filters} = Enum.split_with(filters, &(&1 == "json"))
        value = Enum.reduce(filters, Map.get(values, name), &filter/2)
        if json == [], do: as_text(value), else: Jason.encode!(value)

      {:section, name, inverted?, children} ->
        if set?(Map.get(values, name)) != inverted?, do: render_nodes(children, values), else: ""
    end)
  end

  @doc "Applies one filter; lists apply it to each item."
  def filter(name, values) when is_list(values),
    do: values |> Enum.map(&filter(name, &1)) |> Enum.reject(&is_nil/1)

  def filter("strip_v", "v" <> rest), do: rest
  def filter("bump_" <> part, value) when is_binary(value), do: bump(part, value)
  def filter(_name, value), do: value

  # Matches npm's `semver inc`: a pre-release bumps to its own release first.
  defp bump(part, value) do
    case Regex.run(@version, String.trim(value)) do
      [_, prefix, major, minor, patch | rest] ->
        pre? = match?(["-" <> _ | _], rest)
        [major, minor, patch] = Enum.map([major, minor, patch], &String.to_integer/1)

        {major, minor, patch} =
          case part do
            "major" when pre? and minor == 0 and patch == 0 -> {major, 0, 0}
            "major" -> {major + 1, 0, 0}
            "minor" when pre? and patch == 0 -> {major, minor, 0}
            "minor" -> {major, minor + 1, 0}
            "patch" when pre? -> {major, minor, patch}
            "patch" -> {major, minor, patch + 1}
          end

        "#{prefix}#{major}.#{minor}.#{patch}"

      _ ->
        nil
    end
  end

  def set?(value), do: value not in [nil, false, "", []]

  defp as_text(nil), do: ""
  defp as_text(values) when is_list(values), do: Enum.map_join(values, " ", &as_text/1)
  defp as_text(value) when is_binary(value), do: String.replace(value, ~r/\s*[\r\n]\s*/, " ")
  defp as_text(value), do: to_string(value)
end
