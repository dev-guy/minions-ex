defmodule Minions.Workflow.Commands do
  use Ash.Resource,
    domain: Minions.Workflow,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshTypescript.Resource]

  typescript do
    type_name "Commands"
  end

  actions do
    action :agent_action, :map do
      # Actions.run rejects unknown operations.
      argument :operation, :string, allow_nil?: false

      argument :params, :map, default: %{}

      run fn input, context ->
        Minions.Agents.Actions.run(
          input.arguments.operation,
          input.arguments.params,
          context.actor
        )
      end
    end

    action :configure_review_agent, :map do
      # A harness key; Actions.run checks it names a harness.
      argument :harness, :string, allow_nil?: false

      argument :profile, :string,
        allow_nil?: false,
        # Actions.run checks the profile is plain, review_check or a skill's key.
        constraints: [match: ~r/^[a-z][a-z0-9_-]{0,39}$/]

      argument :model, :string, allow_nil?: false
      argument :effort, :string, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:configure_review_agent, input.arguments, context.actor)
      end
    end

    action :check_pr_reviews, :map do
      # A work item's PR, or a checkout's PR when it has no work item.
      argument :work_item_id, :uuid, allow_nil?: true
      argument :checkout_id, :uuid, allow_nil?: true
      argument :model, :string
      argument :effort, :string
      argument :yolo, :boolean, default: false
      argument :additional_prompt, :string, constraints: [max_length: 10_000]

      run fn input, _context ->
        subject =
          case input.arguments do
            %{work_item_id: id} when is_binary(id) -> id
            %{checkout_id: id} when is_binary(id) -> {:checkout, id}
            _ -> nil
          end

        if is_nil(subject),
          do: Minions.Workflow.Store.fail("invalid_target", "Choose a work item or checkout.")

        Minions.Workflow.ReviewCheck.enqueue(
          subject,
          input.arguments
          |> Map.take([:model, :effort, :yolo, :additional_prompt])
          |> Map.reject(fn {_, v} -> is_nil(v) end)
          |> Map.new(fn {k, v} -> {to_string(k), v} end)
        )
      end
    end

    action :delete_ticket, :map do
      argument :ticket_id, :uuid, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:delete_ticket, input.arguments, context.actor)
      end
    end

    action :refresh_linear_ticket, :map do
      argument :ticket_id, :uuid, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:refresh_linear_ticket, input.arguments, context.actor)
      end
    end

    action :set_priority, :map do
      argument :work_item_id, :uuid, allow_nil?: false
      argument :priority, :integer, allow_nil?: false, constraints: [min: 0, max: 4]

      run fn input, context ->
        Minions.Workflow.Actions.run(:set_priority, input.arguments, context.actor)
      end
    end

    action :set_owner, :map do
      argument :work_item_id, :uuid, allow_nil?: false
      argument :owner, :string, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:set_owner, input.arguments, context.actor)
      end
    end

    action :reconcile_branch, :map do
      argument :work_item_id, :uuid, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:reconcile_branch, input.arguments, context.actor)
      end
    end

    action :update_user_profile, :map do
      argument :first_name, :string,
        allow_nil?: false,
        constraints: [trim?: true, min_length: 1, max_length: 80]

      argument :last_name, :string,
        allow_nil?: false,
        constraints: [trim?: true, min_length: 1, max_length: 80]

      # Left out, the user's current choice is kept; nil uses the system default.
      argument :idle_timeout_minutes, :integer, constraints: [min: 5, max: 1440]

      run fn input, context ->
        changes = Map.take(input.arguments, [:first_name, :last_name])

        changes =
          case Ash.ActionInput.fetch_argument(input, :idle_timeout_minutes) do
            {:ok, minutes} -> Map.put(changes, :idle_timeout_minutes, minutes)
            :error -> changes
          end

        with :ok <- Minions.Workflow.SessionSettings.check_choice(changes[:idle_timeout_minutes]) do
          {:ok, save_profile(context.actor, changes)}
        end
      end
    end

    action :update_idle_timeout, :map do
      # nil uses the system default.
      argument :idle_timeout_minutes, :integer, constraints: [min: 5, max: 1440]

      run fn input, context ->
        minutes = input.arguments[:idle_timeout_minutes]

        with :ok <- Minions.Workflow.SessionSettings.check_choice(minutes) do
          {:ok, save_profile(context.actor, %{idle_timeout_minutes: minutes})}
        end
      end
    end

    action :update_terminal_settings, :map do
      argument :terminal_font_family, :string, allow_nil?: false
      argument :terminal_font_size, :integer, allow_nil?: false

      run fn input, context ->
        with {:ok, user} <-
               Ash.update(context.actor, input.arguments,
                 action: :update_terminal_settings,
                 actor: context.actor
               ) do
          {:ok,
           %{
             font_family: user.terminal_font_family,
             font_size: user.terminal_font_size
           }}
        end
      end
    end

    action :prompt_settings, :map do
      run fn _, _ ->
        {:ok,
         %{
           prompt: Minions.Workflow.PromptSettings.current(),
           pr_assessment_prompt: Minions.Workflow.PromptSettings.pr_assessment(),
           pr_assessment_default: Minions.Workflow.PromptSettings.pr_assessment_default()
         }}
      end
    end

    action :update_pr_assessment_prompt, :map do
      argument :prompt, :string,
        allow_nil?: false,
        constraints: [trim?: true, min_length: 1, max_length: 10_000]

      run fn input, _ ->
        Minions.Workflow.PromptSettings.save_pr_assessment(input.arguments.prompt)
      end
    end

    action :update_prompt_settings, :map do
      argument :prompt, :string,
        allow_nil?: false,
        constraints: [trim?: true, allow_empty?: true, max_length: 10_000]

      run fn input, _ ->
        Minions.Workflow.PromptSettings.save(input.arguments.prompt)
      end
    end

    action :refresh_settings, :map do
      run fn _, _ -> {:ok, Minions.Workflow.RefreshSettings.current()} end
    end

    action :update_refresh_settings, :map do
      argument :git_active_seconds, :integer, allow_nil?: false
      argument :git_idle_seconds, :integer, allow_nil?: false
      argument :github_minutes, :integer, allow_nil?: false
      argument :checkout_scan_minutes, :integer, allow_nil?: false
      argument :ticket_minutes, :integer, allow_nil?: false, default: 15
      argument :harness_usage_minutes, :integer, allow_nil?: false, default: 120

      run fn input, _ -> Minions.Workflow.RefreshSettings.save(input.arguments) end
    end

    action :agent_notification_health, :map do
      run fn _, _ -> {:ok, Minions.Agents.NotificationDrainer.health()} end
    end

    action :session_settings, :map do
      run fn _, _ -> {:ok, Minions.Workflow.SessionSettings.current()} end
    end

    action :update_session_settings, :map do
      argument :default_idle_minutes, :integer, allow_nil?: false
      argument :max_idle_minutes, :integer, allow_nil?: false

      run fn input, context ->
        if context.actor && context.actor.admin,
          do: Minions.Workflow.SessionSettings.save(input.arguments),
          else:
            {:error,
             Minions.Workflow.Error.exception(
               code: "forbidden",
               detail: "Only administrators can change sign-in limits."
             )}
      end
    end

    action :tmux_settings, :map do
      run fn _, _ -> {:ok, Minions.Workflow.TmuxSettings.current()} end
    end

    action :update_tmux_settings, :map do
      argument :application_escape, :boolean, allow_nil?: false
      argument :escape_time, :integer, allow_nil?: false
      argument :history_limit, :integer, allow_nil?: false
      argument :scrollbars, :boolean, allow_nil?: false

      run fn input, _ -> Minions.Workflow.TmuxSettings.save(input.arguments) end
    end

    action :user_session, :map do
      run fn _input, context ->
        Minions.Workflow.Actions.run(:user_session, %{}, context.actor)
      end
    end

    action :configure_linear_api_key, :map do
      argument :api_key, :string, allow_nil?: false, sensitive?: true

      run fn input, context ->
        Minions.Workflow.Actions.run(:configure_linear_api_key, input.arguments, context.actor)
      end
    end

    action :configure_linear_workspace, :map do
      argument :workspace, :string,
        allow_nil?: false,
        constraints: [trim?: true, allow_empty?: true, max_length: 200]

      run fn input, context ->
        Minions.Workflow.Actions.run(:configure_linear_workspace, input.arguments, context.actor)
      end
    end

    action :configure_linear, :map do
      argument :client_id, :string, allow_nil?: false
      argument :client_secret, :string, allow_nil?: false, sensitive?: true

      run fn input, context ->
        if context.actor && context.actor.admin,
          do: Minions.Workflow.Actions.run(:configure_linear, input.arguments, context.actor),
          else:
            {:error,
             Minions.Workflow.Error.exception(
               code: "forbidden",
               detail: "Only administrators can change the Linear OAuth app settings."
             )}
      end
    end

    action :browse_scan_roots, :map do
      argument :path, :string

      run fn input, context ->
        Minions.Workflow.Actions.run(:browse_scan_roots, input.arguments, context.actor)
      end
    end

    action :add_scan_root, :map do
      argument :path, :string, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:add_scan_root, input.arguments, context.actor)
      end
    end

    action :update_scan_root, :map do
      argument :id, :uuid, allow_nil?: false
      argument :enabled, :boolean, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:update_scan_root, input.arguments, context.actor)
      end
    end

    action :remove_scan_root, :map do
      argument :id, :uuid, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:remove_scan_root, input.arguments, context.actor)
      end
    end

    action :update_checkout_comment, :map do
      argument :checkout_id, :uuid, allow_nil?: false
      argument :comment, :string, constraints: [max_length: 50_000]

      run fn input, context ->
        Minions.Workflow.Actions.run(:update_checkout_comment, input.arguments, context.actor)
      end
    end

    action :rename_checkout, :map do
      argument :checkout_id, :uuid, allow_nil?: false
      argument :title, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 120]

      run fn input, context ->
        Minions.Workflow.Actions.run(:rename_checkout, input.arguments, context.actor)
      end
    end

    action :refresh_git_state, :map do
      argument :force, :boolean, default: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:refresh_git_state, input.arguments, context.actor)
      end
    end

    action :refresh_checkout, :map do
      argument :checkout_id, :uuid, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:refresh_checkout, input.arguments, context.actor)
      end
    end

    action :refresh_work_item_pull_request, :map do
      argument :work_item_id, :uuid, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(
          :refresh_work_item_pull_request,
          input.arguments,
          context.actor
        )
      end
    end

    action :remove_checkout, :map do
      argument :checkout_id, :uuid, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:remove_checkout, input.arguments, context.actor)
      end
    end

    action :restore_checkout, :map do
      argument :checkout_id, :uuid, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:restore_checkout, input.arguments, context.actor)
      end
    end

    action :rescan, :map do
      run fn input, context ->
        Minions.Workflow.Actions.run(:rescan, input.arguments, context.actor)
      end
    end

    action :add_work_item_ticket, :map do
      argument :work_item_id, :uuid, allow_nil?: false
      argument :issue_id, :uuid, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:add_work_item_ticket, input.arguments, context.actor)
      end
    end

    action :remove_work_item_ticket, :map do
      argument :work_item_id, :uuid, allow_nil?: false
      argument :ticket_id, :uuid, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:remove_work_item_ticket, input.arguments, context.actor)
      end
    end

    action :set_primary_work_item_ticket, :map do
      argument :work_item_id, :uuid, allow_nil?: false
      argument :issue_id, :uuid, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(
          :set_primary_work_item_ticket,
          input.arguments,
          context.actor
        )
      end
    end

    action :browse_workspace_checkout, :map do
      argument :path, :string, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:browse_workspace_checkout, input.arguments, context.actor)
      end
    end

    action :create_workspace_checkout, :map do
      argument :parent, :string, allow_nil?: false
      argument :name, :string, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:create_workspace_checkout, input.arguments, context.actor)
      end
    end

    action :add_workspace_checkout, :map do
      argument :path, :string, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:add_workspace_checkout, input.arguments, context.actor)
      end
    end

    action :clone_workspace_checkout, :map do
      argument :parent, :string, allow_nil?: false
      argument :name, :string, allow_nil?: false
      argument :repository_id, :uuid, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:clone_workspace_checkout, input.arguments, context.actor)
      end
    end

    action :prepare_workspace_checkout, :map do
      argument :path, :string, allow_nil?: false
      argument :repository_id, :uuid

      run fn input, context ->
        Minions.Workflow.Actions.run(:prepare_workspace_checkout, input.arguments, context.actor)
      end
    end

    action :start_ticket_workspace, :map do
      argument :ticket_id, :uuid, allow_nil?: false
      argument :path, :string, allow_nil?: false
      argument :repository_id, :uuid
      argument :work_item_id, :uuid
      argument :create_new, :boolean, default: false, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:start_ticket_workspace, input.arguments, context.actor)
      end
    end

    action :create_work_item, :map do
      argument :ticket_id, :uuid, allow_nil?: false
      argument :repository_id, :uuid, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:create_work_item, input.arguments, context.actor)
      end
    end

    action :reservation_work_items, :map do
      argument :issue_id, :uuid, allow_nil?: false
      argument :checkout_id, :uuid, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:reservation_work_items, input.arguments, context.actor)
      end
    end

    action :reserve_linear_checkout, :map do
      argument :issue_id, :uuid, allow_nil?: false
      argument :checkout_id, :uuid, allow_nil?: false
      argument :work_item_id, :uuid
      argument :create_new, :boolean, default: false, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:reserve_linear_checkout, input.arguments, context.actor)
      end
    end

    action :reserve_existing_checkout, :map do
      argument :ticket_id, :uuid, allow_nil?: false
      argument :checkout_id, :uuid, allow_nil?: false
      argument :work_item_id, :uuid
      argument :create_new, :boolean, default: false, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:reserve_existing_checkout, input.arguments, context.actor)
      end
    end

    action :reserve_checkout, :map do
      argument :work_item_id, :uuid, allow_nil?: false
      argument :checkout_id, :uuid, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:reserve_checkout, input.arguments, context.actor)
      end
    end

    action :release_checkout, :map do
      argument :work_item_id, :uuid, allow_nil?: false
      argument :confirm_open_sessions, :boolean, default: false, allow_nil?: false
      argument :stop_open_sessions, :boolean, default: false, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:release_checkout, input.arguments, context.actor)
      end
    end

    action :prepare_branch, :map do
      argument :work_item_id, :uuid, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:prepare_branch, input.arguments, context.actor)
      end
    end

    action :development_helper, :map do
      argument :work_item_id, :uuid, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:development_helper, input.arguments, context.actor)
      end
    end

    action :transition, :map do
      argument :work_item_id, :uuid, allow_nil?: false
      argument :expected_status, :string, allow_nil?: false
      argument :target, :string, allow_nil?: false
      argument :rationale, :string

      run fn input, context ->
        Minions.Workflow.Actions.run(:transition, input.arguments, context.actor)
      end
    end

    action :request_reviews, :map do
      argument :work_item_id, :uuid, allow_nil?: false
      argument :reviewers, {:array, :string}, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:request_reviews, input.arguments, context.actor)
      end
    end

    action :record_review, :map do
      argument :cycle_id, :uuid, allow_nil?: false
      argument :reviewer, :string, allow_nil?: false
      argument :decision, :string, allow_nil?: false
      argument :rationale, :string, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:record_review, input.arguments, context.actor)
      end
    end

    action :link_pull_request, :map do
      argument :work_item_id, :uuid, allow_nil?: false
      argument :number, :integer, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:link_pull_request, input.arguments, context.actor)
      end
    end

    action :branch_pull_requests, :map do
      argument :work_item_id, :uuid, allow_nil?: true
      argument :checkout_id, :uuid, allow_nil?: true

      run fn input, context ->
        Minions.Workflow.Actions.run(:branch_pull_requests, input.arguments, context.actor)
      end
    end

    action :choose_checkout_pull_request, :map do
      argument :checkout_id, :uuid, allow_nil?: false
      argument :number, :integer, allow_nil?: false, constraints: [min: 1]

      run fn input, context ->
        Minions.Workflow.Actions.run(
          :choose_checkout_pull_request,
          input.arguments,
          context.actor
        )
      end
    end

    # Antigravity reads hooks only from its configuration, so the inbox's hooks are
    # installed there on request and removed on disconnect.
    action :antigravity_inbox, :map do
      argument :connect, :boolean, allow_nil?: true

      run fn input, context ->
        Minions.Workflow.Actions.run(:antigravity_inbox, input.arguments, context.actor)
      end
    end

    action :set_review_check_harness, :map do
      argument :harness, :string, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:set_review_check_harness, input.arguments, context.actor)
      end
    end

    action :github_accounts, :map do
      run fn input, context ->
        Minions.Workflow.Actions.run(:github_accounts, input.arguments, context.actor)
      end
    end

    action :set_github_identity, :map do
      argument :repository_id, :uuid, allow_nil?: true
      argument :work_item_id, :uuid, allow_nil?: true
      # Empty clears it: a work item then uses its repository's, a repository gh's active one.
      argument :github_login, :string, allow_nil?: true

      run fn input, context ->
        Minions.Workflow.Actions.run(:set_github_identity, input.arguments, context.actor)
      end
    end

    action :sync_github, :map do
      run fn input, context ->
        Minions.Workflow.Actions.run(:sync_github, input.arguments, context.actor)
      end
    end

    action :pull_request_titles, :map do
      argument :urls, {:array, :string},
        allow_nil?: false,
        constraints: [
          max_length: 100,
          items: [match: ~r{^https://github\.com/[\w.-]+/[\w.-]+/pull/\d+$}]
        ]

      run fn input, _context ->
        Minions.Workflow.Actions.run(:pull_request_titles, input.arguments)
      end
    end

    action :linear_teams, :map do
      run fn input, context ->
        Minions.Workflow.Actions.run(:linear_teams, input.arguments, context.actor)
      end
    end

    action :linear_search_options, :map do
      argument :team_prefixes, {:array, :string}, default: []

      argument :kind, :string,
        allow_nil?: false,
        constraints: [match: ~r/^(team|assignee|cycle|status)$/]

      argument :team_prefix, :string, constraints: [min_length: 1, max_length: 100]

      run fn input, context ->
        Minions.Workflow.Actions.run(:linear_search_options, input.arguments, context.actor)
      end
    end

    action :search_linear, :map do
      argument :team_prefixes, {:array, :string}, default: []
      argument :term, :string, allow_nil?: false, default: "", constraints: [allow_empty?: true]
      argument :assignee_ids, {:array, :uuid}, default: []
      argument :cycle_ids, {:array, :uuid}, default: []
      argument :status_ids, {:array, :uuid}, default: []
      argument :after_cursor, :string
      argument :team_prefix, :string, constraints: [min_length: 1, max_length: 100]

      argument :source, :string,
        default: "auto",
        constraints: [match: ~r/^(auto|tracked|linear)$/]

      run fn input, context ->
        Minions.Workflow.Actions.run(:search_linear, input.arguments, context.actor)
      end
    end

    action :linear_ticket_titles, :map do
      argument :identifiers, {:array, :string},
        allow_nil?: false,
        constraints: [max_length: 100, items: [match: ~r/^[A-Z][A-Z0-9]*-\d+$/]]

      run fn input, context ->
        Minions.Workflow.Actions.run(:linear_ticket_titles, input.arguments, context.actor)
      end
    end

    action :track_linear_ticket, :map do
      argument :issue_id, :uuid, allow_nil?: false

      run fn input, context ->
        Minions.Workflow.Actions.run(:track_linear_ticket, input.arguments, context.actor)
      end
    end

    action :recommendations, :map do
      run fn input, context ->
        Minions.Workflow.Actions.run(:recommendations, input.arguments, context.actor)
      end
    end
  end

  policies do
    policy always() do
      authorize_if actor_present()
    end
  end

  defp save_profile(actor, changes) do
    user = Ash.update!(actor, changes, action: :update_profile, actor: actor)

    %{
      first_name: user.first_name,
      last_name: user.last_name,
      idle_timeout_minutes: user.idle_timeout_minutes,
      idle_effective_minutes: Minions.Workflow.SessionSettings.idle_minutes(user)
    }
  end
end
