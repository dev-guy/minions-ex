defmodule Minions.Integrations.Linear do
  require Ash.Query
  require Logger
  import Minions.Workflow.Store
  alias Minions.Workflow.{Credential, Ticket, Integration, LinearConnection}

  def configure(client_id, client_secret) do
    if String.trim(client_id) == "" or String.trim(client_secret) == "",
      do: fail("credentials_required", "Enter the OAuth client ID and secret.")

    {:ok, _} =
      transaction(fn ->
        upsert(Credential, [name: "linear"], %{
          name: "linear",
          client_id: client_id,
          client_secret: client_secret
        })

        upsert(Integration, [name: "linear"], %{name: "linear", status: "configured", error: nil})
      end)

    %{}
  end

  @doc "The saved Linear workspace slug, or nil."
  def workspace do
    case find(Integration, name: "linear") do
      %{workspace: workspace} -> workspace
      nil -> nil
    end
  end

  @doc """
  Saves the workspace slug ticket links use. Accepts the slug or any Linear URL in the
  workspace; blank clears it.
  """
  def configure_workspace(value) do
    workspace = normalize_workspace(value)

    {:ok, _} =
      transaction(fn ->
        upsert(Integration, [name: "linear"], %{name: "linear", workspace: workspace})
      end)

    %{workspace: workspace}
  end

  defp normalize_workspace(value) do
    value = value |> String.trim() |> String.trim_trailing("/")

    slug =
      case Regex.run(~r{\A(?:https?://)?linear\.app/([^/?#]+)}i, value) do
        [_, slug] -> slug
        nil -> value
      end
      |> String.downcase()

    cond do
      slug == "" ->
        nil

      Regex.match?(~r/\A[a-z0-9][a-z0-9-]{0,63}\z/, slug) ->
        slug

      true ->
        fail("invalid_workspace", "Enter the workspace slug, such as acme in linear.app/acme.")
    end
  end

  def credential,
    do:
      find(Credential, name: "linear") ||
        fail("linear_not_configured", "Configure Linear OAuth in Settings first.")

  def callback_url, do: MinionsWeb.Endpoint.url() <> "/integrations/linear/callback"

  def authorize_url(state) do
    c = credential()

    "https://linear.app/oauth/authorize?" <>
      URI.encode_query(%{
        client_id: c.client_id,
        redirect_uri: callback_url(),
        response_type: "code",
        scope: "read",
        state: state
      })
  end

  def exchange(code, user) do
    {:ok, _} =
      transaction(fn ->
        c = credential()

        tokens =
          token_request(%{
            client_id: c.client_id,
            client_secret: c.client_secret,
            code: code,
            redirect_uri: callback_url(),
            grant_type: "authorization_code"
          })

        save_tokens(user, tokens)
      end)

    :ok
  end

  def connection(user) do
    require Ash.Query
    LinearConnection |> Ash.Query.filter(user_id == ^user.id) |> Ash.read_one!(actor: user)
  end

  def session(user) do
    c = connection(user)

    %{
      email: to_string(user.email),
      username: to_string(user.username || user.email),
      admin: user.admin,
      first_name: user.first_name,
      last_name: user.last_name,
      idle_timeout_minutes: user.idle_timeout_minutes,
      idle_effective_minutes: Minions.Workflow.SessionSettings.idle_minutes(user),
      idle_settings: Minions.Workflow.SessionSettings.current(),
      user_id: user.id,
      linear: %{
        status: if(c, do: c.status, else: "disconnected"),
        auth_type: c && c.auth_type,
        error: c && c.error,
        synced_at: c && c.synced_at
      },
      callback_url: callback_url()
    }
  end

  def configure_api_key(user, api_key) do
    api_key = String.trim(api_key)
    if api_key == "", do: fail("api_key_required", "Enter your Linear personal API key.")

    case graphql(api_key, "api_key", "query { viewer { id } }", %{}) do
      {:ok, %{status: 200, body: %{"data" => %{"viewer" => %{"id" => id}}} = body}}
      when is_binary(id) and not is_map_key(body, "errors") ->
        :ok

      _ ->
        fail(
          "linear_key_invalid",
          "Could not verify this key. Check that it is valid and has Read permission, then try again. Your existing connection has not changed."
        )
    end

    {:ok, _} =
      transaction(fn ->
        attrs = %{
          auth_type: "api_key",
          api_key: api_key,
          access_token: nil,
          refresh_token: nil,
          expires_at: nil,
          status: "connected",
          error: nil,
          synced_at: nil
        }

        persist_connection(user, attrs)
      end)

    %{}
  end

  defp credentials(user) do
    {:ok, result} =
      transaction(fn ->
        connection =
          connection(user) ||
            fail(
              "linear_not_connected",
              "Add a personal API key or connect with OAuth in your settings."
            )

        case connection.auth_type do
          "api_key" ->
            loaded = Ash.load!(connection, :api_key, actor: user)

            if is_nil(loaded.api_key),
              do: fail("api_key_required", "Configure your Linear API key in Settings.")

            {"api_key", loaded.api_key}

          "oauth" ->
            {"oauth", oauth_token(user, connection)}
        end
      end)

    result
  end

  defp oauth_token(user, connection) do
    if connection.expires_at &&
         DateTime.compare(connection.expires_at, DateTime.add(now(), 60)) == :gt do
      connection.access_token
    else
      c = credential()

      tokens =
        token_request(%{
          client_id: c.client_id,
          client_secret: c.client_secret,
          refresh_token: connection.refresh_token,
          grant_type: "refresh_token"
        })

      save_tokens(user, tokens).access_token
    end
  end

  defp persist_connection(user, attrs) do
    case connection(user) do
      nil -> Ash.create!(LinearConnection, Map.put(attrs, :user_id, user.id), authorize?: false)
      existing -> Ash.update!(existing, attrs, authorize?: false)
    end
  end

  def save_tokens(user, tokens) do
    existing = connection(user)

    attrs = %{
      auth_type: "oauth",
      api_key: nil,
      access_token: tokens["access_token"],
      refresh_token: tokens["refresh_token"] || (existing && existing.refresh_token),
      expires_at: DateTime.add(now(), tokens["expires_in"] || 86_400),
      status: "connected",
      error: nil
    }

    # This adapter is the trusted writer. User-facing reads are scoped by Ash policy.
    if existing,
      do: Ash.update!(existing, attrs, authorize?: false),
      else: Ash.create!(LinearConnection, Map.put(attrs, :user_id, user.id), authorize?: false)
  end

  defp token_request(form) do
    opts =
      Keyword.merge(
        [form: form, retry: false, receive_timeout: 15_000],
        Application.get_env(:minions, :linear_req_options, [])
      )

    case Req.post("https://api.linear.app/oauth/token", opts) do
      {:ok, %{status: 200, body: %{"access_token" => _} = body}} ->
        body

      result ->
        # Linear's error code and description name the cause (a callback URL that
        # does not match the app, a wrong secret, an expired code) without
        # repeating the secret or the code.
        Logger.warning(
          "Linear OAuth #{form.grant_type} failed: #{token_failure(result)} " <>
            "(callback #{callback_url()})"
        )

        fail(
          "linear_auth_failed",
          "Linear authorization failed. Check OAuth settings and reconnect."
        )
    end
  end

  defp token_failure({:ok, %{status: status, body: %{"error" => error} = body}}),
    do: "HTTP #{status} #{error}: #{body["error_description"] || "no description"}"

  defp token_failure({:ok, %{status: status}}), do: "HTTP #{status}"
  defp token_failure({:error, exception}), do: Exception.message(exception)

  def teams(user) do
    {auth_type, credential} = credentials(user)
    %{teams: fetch_teams(auth_type, credential, nil, []) |> Enum.sort_by(& &1["key"])}
  end

  defp fetch_teams(auth_type, credential, cursor, acc) do
    query =
      "query($after: String) { teams(first: 100, after: $after) { nodes { id key name } pageInfo { hasNextPage endCursor } } }"

    case graphql(credential, auth_type, query, %{after: cursor}) do
      {:ok,
       %{
         status: 200,
         body: %{"data" => %{"teams" => %{"nodes" => nodes, "pageInfo" => page}}} = body
       }}
      when not is_map_key(body, "errors") ->
        finish_teams_page(page, auth_type, credential, cursor, Enum.reverse(nodes, acc))

      _ ->
        fail("linear_teams_failed", "Could not load teams from Linear. Try again.")
    end
  end

  defp finish_teams_page(%{"hasNextPage" => false}, _auth_type, _credential, _cursor, acc),
    do: Enum.reverse(acc)

  defp finish_teams_page(
         %{"hasNextPage" => true, "endCursor" => next},
         auth_type,
         credential,
         cursor,
         acc
       )
       when is_binary(next) and next != cursor,
       do: fetch_teams(auth_type, credential, next, acc)

  defp finish_teams_page(_page, _auth_type, _credential, _cursor, _acc),
    do: fail("linear_teams_failed", "Could not load teams from Linear. Try again.")

  def search_options(user, "team", _team_prefix) do
    %{teams: teams} = teams(user)

    %{
      options:
        Enum.map(teams, fn team ->
          %{id: team["key"], label: "#{team["key"]} · #{team["name"]}"}
        end)
    }
  end

  def search_options(user, kind, team_prefix) do
    {auth_type, credential} = credentials(user)

    {field, filter_type, selection} =
      case kind do
        "assignee" -> {"users", "UserFilter", "id name displayName email"}
        "cycle" -> {"cycles", "CycleFilter", "id name number team { key }"}
        "status" -> {"workflowStates", "WorkflowStateFilter", "id name team { key }"}
      end

    filter =
      if kind == "assignee", do: %{}, else: team_filter(team_prefix)

    query =
      "query($after: String, $filter: #{filter_type}) { #{field}(first: 100, after: $after, filter: $filter) { nodes { #{selection} } pageInfo { hasNextPage endCursor } } }"

    nodes =
      fetch_search_options(auth_type, credential, query, field, filter, nil, MapSet.new(), [])

    %{
      options:
        Enum.map(nodes, fn node ->
          label =
            case kind do
              "assignee" ->
                "#{node["displayName"] || node["name"]} · #{node["email"]}"

              "cycle" ->
                "#{get_in(node, ["team", "key"])} · #{node["name"] || "Cycle #{node["number"]}"}"

              "status" ->
                "#{get_in(node, ["team", "key"])} · #{node["name"]}"
            end

          %{id: node["id"], label: label}
        end)
        |> Enum.sort_by(&String.downcase(&1.label))
    }
  end

  defp fetch_search_options(auth_type, credential, query, field, filter, cursor, seen, acc) do
    with {:ok, %{status: 200, body: %{"data" => data} = body}} <-
           graphql(credential, auth_type, query, %{after: cursor, filter: filter}),
         false <- Map.has_key?(body, "errors"),
         %{"nodes" => nodes, "pageInfo" => page} <- data[field] do
      acc = Enum.reverse(nodes, acc)
      next = page["endCursor"]

      cond do
        page["hasNextPage"] == false ->
          Enum.reverse(acc)

        page["hasNextPage"] == true && is_binary(next) && !MapSet.member?(seen, next) ->
          fetch_search_options(
            auth_type,
            credential,
            query,
            field,
            filter,
            next,
            MapSet.put(seen, next),
            acc
          )

        true ->
          fail("linear_options_failed", "Could not load search filters from Linear. Try again.")
      end
    else
      _ -> fail("linear_options_failed", "Could not load search filters from Linear. Try again.")
    end
  end

  def search(
        user,
        term,
        after_cursor \\ nil,
        source \\ "auto",
        team_prefix \\ nil,
        filters \\ %{}
      ) do
    term = String.trim(term)

    team_prefix =
      case Map.get(filters, :team_prefixes) do
        teams when teams in [nil, []] -> team_prefix
        teams -> teams
      end

    filtered? =
      Enum.any?(
        filters |> Map.take([:assignee_ids, :cycle_ids, :status_ids]) |> Map.values(),
        &(&1 not in [nil, []])
      )

    team_filtered? = team_prefix not in [nil, "", []]

    if term == "" && !filtered? && !team_filtered?,
      do: fail("search_required", "Enter a ticket ID or search text.")

    cond do
      filtered? || term == "" ->
        issue_filter = build_issue_filter(team_prefix, filters)

        issue_filter =
          if source == "tracked" do
            ids = Ticket |> Ash.read!() |> Enum.map(& &1.linear_id)
            Map.put(issue_filter, :id, %{in: ids})
          else
            issue_filter
          end

        remote_search(user, term, after_cursor, team_prefix, issue_filter)

      source != "linear" &&
          (is_nil(after_cursor) || String.starts_with?(after_cursor, "local:")) ->
        offset =
          case after_cursor do
            nil ->
              0

            "local:" <> value ->
              case Integer.parse(value) do
                {offset, ""} when offset >= 0 -> offset
                _ -> fail("invalid_cursor", "Search again to restart pagination.")
              end
          end

        query =
          Ticket
          |> Ash.Query.for_read(:list)
          |> Ash.Query.filter(
            contains(string_downcase(identifier), ^String.downcase(term)) or
              contains(string_downcase(title), ^String.downcase(term))
          )

        prefixes = List.wrap(team_prefix)

        query =
          if team_prefix in [nil, "", []],
            do: query,
            else:
              Ash.Query.filter(query, fragment("split_part(?, '-', 1)", identifier) in ^prefixes)

        page = Ash.read!(query, page: [limit: 25, offset: offset, count: true])

        if page.count > 0 || offset > 0 || source == "tracked" do
          %{
            "source" => "cache",
            "nodes" =>
              Enum.map(page.results, fn ticket ->
                %{
                  "id" => ticket.linear_id,
                  "trackedTicketId" => ticket.id,
                  "trackedArchived" => ticket.archived,
                  "identifier" => ticket.identifier,
                  "title" => ticket.title,
                  "url" => ticket.url,
                  "state" => %{"name" => ticket.linear_status},
                  "parent" =>
                    ticket.parent_identifier &&
                      %{
                        "identifier" => ticket.parent_identifier,
                        "title" => ticket.parent_title
                      }
                }
              end),
            "pageInfo" => %{
              "hasNextPage" => page.more?,
              "endCursor" => if(page.more?, do: "local:#{offset + 25}", else: nil)
            }
          }
        else
          remote_search(user, term, nil, team_prefix)
        end

      true ->
        remote_search(user, term, after_cursor, team_prefix)
    end
  end

  defp team_filter(prefix) when prefix in [nil, "", []], do: %{}
  defp team_filter(prefixes) when is_list(prefixes), do: %{team: %{key: %{in: prefixes}}}
  defp team_filter(prefix), do: %{team: %{key: %{eq: prefix}}}

  defp build_issue_filter(team_prefix, filters) do
    base = team_filter(team_prefix)

    Enum.reduce(
      [assignee_ids: :assignee, cycle_ids: :cycle, status_ids: :state],
      base,
      fn {argument, relation}, acc ->
        case Map.get(filters, argument, []) do
          ids when ids in [nil, []] -> acc
          ids -> Map.put(acc, relation, %{id: %{in: ids}})
        end
      end
    )
  end

  defp remote_search(user, term, after_cursor, team_prefix, issue_filter \\ nil)

  defp remote_search(_user, _term, _after_cursor, _team_prefix, %{id: %{in: []}}),
    do: %{
      "source" => "linear",
      "nodes" => [],
      "pageInfo" => %{"hasNextPage" => false, "endCursor" => nil}
    }

  defp remote_search(user, term, after_cursor, team_prefix, issue_filter) do
    {auth_type, credential} = credentials(user)

    {query, variables, result_key} =
      if term == "" do
        {"query($after: String, $filter: IssueFilter) { issues(first: 25, after: $after, filter: $filter) { nodes { id identifier title url assignee { name displayName } cycle { name number } state { name } parent { identifier title url } } pageInfo { hasNextPage endCursor } } }",
         %{after: after_cursor, filter: issue_filter}, "issues"}
      else
        query =
          "query($term: String!, $after: String, $filter: IssueFilter) { searchIssues(term: $term, first: 25, after: $after, filter: $filter) { nodes { id identifier title url assignee { name displayName } cycle { name number } state { name } parent { identifier title url } } pageInfo { hasNextPage endCursor } } }"

        variables = %{term: term, after: after_cursor}
        filter = issue_filter || build_issue_filter(team_prefix, %{})

        variables =
          if map_size(filter) == 0, do: variables, else: Map.put(variables, :filter, filter)

        {query, variables, "searchIssues"}
      end

    case graphql(credential, auth_type, query, variables) do
      {:ok, %{status: 200, body: %{"data" => %{^result_key => results}} = body}}
      when not is_map_key(body, "errors") ->
        ids = Enum.map(results["nodes"], & &1["id"])

        tracked =
          Ticket
          |> Ash.Query.filter(linear_id in ^ids)
          |> Ash.read!()
          |> Map.new(&{&1.linear_id, &1})

        results
        |> Map.put("source", "linear")
        |> Map.update!("nodes", fn nodes ->
          Enum.map(nodes, fn node ->
            ticket = Map.get(tracked, node["id"])

            node
            |> Map.put("trackedTicketId", ticket && ticket.id)
            |> Map.put("trackedArchived", !!(ticket && ticket.archived))
          end)
        end)

      _ ->
        fail("linear_search_failed", "Linear search failed or was rate limited. Try again.")
    end
  end

  def track(user, issue_id) do
    case find(Ticket, linear_id: issue_id) do
      nil ->
        issue = fetch_issue(user, issue_id)
        {:ok, ticket} = transaction(fn -> track_issue(issue) end)
        %{id: ticket.id}

      ticket ->
        %{id: ticket.id}
    end
  end

  def refresh_ticket(user, ticket_id) do
    ticket = get(Ticket, ticket_id)
    issue = fetch_issue(user, ticket.linear_id)

    if issue["id"] != ticket.linear_id,
      do:
        fail(
          "linear_ticket_mismatch",
          "Linear returned a different ticket. The saved snapshot was not changed."
        )

    {:ok, refreshed} = transaction(fn -> observe(issue) end)
    %{id: refreshed.id}
  end

  # Titles by identifier: saved tickets first, then Linear for the rest.
  def ticket_titles(user, identifiers) do
    identifiers = Enum.uniq(identifiers)

    saved =
      Ticket
      |> Ash.Query.filter(identifier in ^identifiers)
      |> Ash.Query.select([:identifier, :title])
      |> Ash.read!()
      |> Map.new(&{&1.identifier, &1.title})

    %{titles: Map.merge(remote_titles(user, identifiers -- Map.keys(saved)), saved)}
  end

  defp remote_titles(_user, []), do: %{}

  defp remote_titles(user, identifiers) do
    {auth_type, credential} = credentials(user)
    keys = Enum.with_index(identifiers, &{"t#{&2}", &1})
    params = Enum.map_join(keys, ", ", fn {key, _} -> "$#{key}: String!" end)

    fields =
      Enum.map_join(keys, " ", fn {key, _} ->
        "#{key}: issue(id: $#{key}) { identifier title }"
      end)

    # Unknown IDs come back as errors beside the issues that were found.
    case graphql(credential, auth_type, "query(#{params}) { #{fields} }", Map.new(keys)) do
      {:ok, %{status: 200, body: %{"data" => %{} = data}}} ->
        for {_, %{"identifier" => id, "title" => title}} <- data, into: %{}, do: {id, title}

      _ ->
        %{}
    end
  rescue
    Minions.Workflow.Error -> %{}
  end

  def track_issue(issue), do: find(Ticket, linear_id: issue["id"]) || observe(issue)

  def fetch_issue(user, issue_id) do
    {auth_type, credential} = credentials(user)

    query =
      "query($id: String!) { issue(id: $id) { id identifier title description url createdAt assignee { name displayName } cycle { name number } state { name type } parent { identifier title } } }"

    case graphql(credential, auth_type, query, %{id: issue_id}) do
      {:ok, %{status: 200, body: %{"data" => %{"issue" => %{"id" => _} = issue}} = body}}
      when not is_map_key(body, "errors") ->
        issue

      _ ->
        fail(
          "linear_ticket_unavailable",
          "Could not access this Linear ticket. Try searching again."
        )
    end
  end

  defp graphql(credential, auth_type, query, variables) do
    authorization = if auth_type == "api_key", do: credential, else: "Bearer " <> credential

    opts = [
      headers: [{"authorization", authorization}],
      json: %{query: query, variables: variables},
      retry: false,
      receive_timeout: 20_000
    ]

    Req.post(
      "https://api.linear.app/graphql",
      Keyword.merge(opts, Application.get_env(:minions, :linear_req_options, []))
    )
  end

  defp cycle_label(%{"name" => name}) when is_binary(name) and byte_size(name) > 0, do: name
  defp cycle_label(%{"number" => number}) when is_integer(number), do: "Cycle #{number}"
  defp cycle_label(_cycle), do: nil

  defp observe(issue) do
    upsert(Ticket, [linear_id: issue["id"]], %{
      linear_id: issue["id"],
      identifier: issue["identifier"],
      title: issue["title"],
      url: issue["url"],
      description: issue["description"],
      linear_status: get_in(issue, ["state", "name"]),
      linear_state_type: get_in(issue, ["state", "type"]),
      assignee: get_in(issue, ["assignee", "displayName"]) || get_in(issue, ["assignee", "name"]),
      linear_created_at: issue["createdAt"],
      cycle: cycle_label(issue["cycle"]),
      parent_identifier: get_in(issue, ["parent", "identifier"]),
      parent_title: get_in(issue, ["parent", "title"]),
      synced_at: now()
    })
  end
end
