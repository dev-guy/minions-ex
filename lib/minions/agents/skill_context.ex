defmodule Minions.Agents.SkillContext do
  @moduledoc """
  Workspace values a skill's template and field defaults can refer to, and the
  requirements a skill declares on them.

  `build/3` reads the cheap values. The rest call GitHub or git, so `prepare/3`
  resolves them only when a skill's template, a field default or a field's option
  source needs them.
  """
  import Minions.Workflow.Store
  alias Minions.Agents.{SkillSources, SkillTemplate}
  alias Minions.Workflow.{ReviewCheck, Repository, Ticket, WorkingDirectory, WorkItem}

  @eager ~w(ticket.identifier ticket.url ticket.title pr.url pr.branch branch repository directory.path)
  @release ~w(release.latest.tag release.latest.name release.latest.url)
  @lazy @release ++ ~w(git.tag)
  @keys @eager ++ @lazy
  def keys, do: @keys

  @option_sources [:releases, :tags, :branches]
  def option_sources, do: @option_sources

  def build(item, directory, info) do
    ticket = item && get(Ticket, item.ticket_id)
    repository = if item, do: get(Repository, item.repository_id).name, else: Map.get(info, :name)
    pr = pr(item, directory, repository, info.branch)

    %{
      "ticket.identifier" => ticket && ticket.identifier,
      "ticket.url" => ticket && ticket.url,
      "ticket.title" => ticket && ticket.title,
      "pr.url" => pr && pr.url,
      "pr.branch" => pr && pr.branch,
      "branch" => info.branch,
      "repository" => repository,
      "directory.path" => directory.path
    }
  end

  defp pr(nil, directory, repository, _branch), do: directory_pr(directory, repository)

  # The stored PR can lag a branch switch, a newly opened PR or a reservation
  # that reused an older work item until the next sync, so a PR on another branch
  # is refreshed once before it is used. Syncing the checkout first lets the work
  # item follow it to its ticket's branch and that branch's PR. A missing PR waits
  # for the regular sync, which keeps building the context free of GitHub calls.
  defp pr(item, directory, repository, branch) do
    case item_pr(item, directory, repository) do
      %{branch: other} = stale when other != branch ->
        try do
          Minions.Integrations.GitHub.sync_directories([get(WorkingDirectory, directory.id)])
          Minions.Integrations.GitHub.refresh_work_item(get(WorkItem, item.id))
          item_pr(item, get(WorkingDirectory, directory.id), repository)
        rescue
          Minions.Workflow.Error -> stale
        end

      current ->
        current
    end
  end

  # Until the PR sync links the ticket's PR, the checkout's own scan stands in for it.
  defp item_pr(item, directory, repository) do
    ReviewCheck.target(item)
  rescue
    Minions.Workflow.Error -> directory_pr(directory, repository)
  end

  defp directory_pr(%{pr_number: number} = directory, repository)
       when is_integer(number) and is_binary(repository),
       do: %{url: "https://github.com/#{repository}/pull/#{number}", branch: directory.branch}

  defp directory_pr(_directory, _repository), do: nil

  @doc """
  The context with the values `definition` reads resolved, the dynamic options of
  its fields keyed by field name, and a message per value or field that could not
  be read. A value that failed is nil; a field whose options failed has nil options.

  With `strict: true`, a value the template itself inserts must resolve, or the
  call fails: a run never starts with a release or tag silently left out.
  """
  def prepare(definition, context, opts \\ []) do
    {context, errors} = resolve(context, value_names(definition))
    {options, option_errors} = options(definition, context)

    if opts[:strict] do
      case Enum.find_value(template_names(definition), &errors[&1]) do
        nil -> :ok
        message -> fail("context_unavailable", message)
      end
    end

    {context, options, Enum.uniq(Map.values(errors) ++ option_errors)}
  end

  @doc "Resolves `names` into the context, failing on the first value that cannot be read."
  def resolve!(context, names) do
    {context, errors} = resolve(context, names)

    case Map.values(errors) do
      [] -> context
      [message | _] -> fail("context_unavailable", message)
    end
  end

  defp resolve(context, names) do
    names
    |> Enum.filter(&(&1 in @lazy and not Map.has_key?(context, &1)))
    |> Enum.map(&group/1)
    |> Enum.uniq()
    |> Enum.reduce({context, %{}}, fn group, {context, errors} ->
      case read(group, context) do
        {:ok, values} ->
          {Map.merge(context, values), errors}

        {:error, message} ->
          keys = keys_of(group)

          {Map.merge(context, Map.new(keys, &{&1, nil})),
           Map.merge(errors, Map.new(keys, &{&1, message}))}
      end
    end)
  end

  defp group(key) when key in @release, do: :release
  defp group("git.tag"), do: :git_tag

  defp keys_of(group), do: Enum.filter(@lazy, &(group(&1) == group))

  defp read(:release, context) do
    with {:ok, release} <- SkillSources.latest_release(context["repository"]) do
      release = release || %{}

      {:ok,
       %{
         "release.latest.tag" => release[:tag],
         "release.latest.name" => release[:name],
         "release.latest.url" => release[:url]
       }}
    end
  end

  defp read(:git_tag, context) do
    with {:ok, tag} <- SkillSources.nearest_tag(context["directory.path"]),
         do: {:ok, %{"git.tag" => tag}}
  end

  defp options(definition, context) do
    sources = definition.fields |> Enum.map(& &1.options_from) |> Enum.reject(&is_nil/1)

    read =
      sources
      |> Enum.uniq()
      |> Map.new(fn source -> {source, options_of(source, context)} end)

    options =
      for %{options_from: source, name: name} <- definition.fields, source, into: %{} do
        case read[source] do
          {:ok, options} -> {name, options}
          {:error, _} -> {name, nil}
        end
      end

    errors = for {_, {:error, message}} <- read, do: message
    {options, errors}
  end

  defp options_of(:releases, context), do: SkillSources.releases(context["repository"])
  defp options_of(:tags, context), do: SkillSources.tags(context["directory.path"])
  defp options_of(:branches, context), do: SkillSources.branches(context["directory.path"])

  defp value_names(definition) do
    defaults =
      Enum.flat_map(definition.fields, fn
        %{default: nil} -> []
        %{default: default} -> names(default)
      end)

    Enum.uniq(template_names(definition) ++ defaults)
  end

  defp template_names(definition), do: names(definition.template)

  defp names(template) do
    case SkillTemplate.parse(template) do
      {:ok, nodes} -> SkillTemplate.names(nodes)
      {:error, _} -> []
    end
  end

  def check_requirements!(definition, context) do
    if :pr in definition.requires do
      if is_nil(context["pr.url"]),
        do:
          fail(
            "pr_required",
            "#{definition.label} needs a PR. Refresh the directory or open one."
          )

      if context["pr.branch"] != context["branch"],
        do:
          fail(
            "branch_changed",
            "The checkout is on #{context["branch"] || "a detached HEAD"}, but its PR is on #{context["pr.branch"]}. Rescan the directory or link its PR."
          )
    end

    if :ticket in definition.requires and
         not (is_binary(context["ticket.identifier"]) and
                Regex.match?(~r/^[A-Z][A-Z0-9]*-\d+$/, context["ticket.identifier"])),
       do: fail("ticket_required", "#{definition.label} needs a reserved Linear ticket.")

    if context["branch"] in definition.branch_not,
      do: fail("invalid_branch", "#{definition.label} cannot run on #{context["branch"]}.")

    :ok
  end

  @doc """
  The context keys a run depends on: those its template reads and those its
  requirements check. A retry fails when any of them changed. Field defaults are
  not dependencies; the run keeps the values the form submitted.
  """
  def dependencies(definition) do
    {:ok, nodes} = Minions.Agents.SkillTemplate.parse(definition.template)
    read = Minions.Agents.SkillTemplate.names(nodes)

    required =
      Enum.flat_map(definition.requires, fn
        :pr -> ["pr.url", "pr.branch", "branch"]
        :ticket -> ["ticket.identifier"]
      end)

    branch = if definition.branch_not == [], do: [], else: ["branch"]
    Enum.uniq(read ++ required ++ branch) |> Enum.filter(&(&1 in @keys))
  end
end
