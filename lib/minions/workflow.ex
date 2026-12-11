defmodule Minions.Workflow do
  use Ash.Domain, otp_app: :minions, extensions: [AshTypescript.Rpc]

  typescript_rpc do
    resource Minions.Workflow.AgentSettings do
      rpc_action :list_agent_settings, :read
    end

    resource Minions.Workflow.ReviewCheckSettings do
      rpc_action :list_review_check_settings, :read
    end

    resource Minions.Agents.Harness do
      rpc_action :list_harnesses, :list
      rpc_action :configure_harness, :configure
      rpc_action :check_harness_usage, :check_usage
    end

    resource Minions.Agents.SkillDefinition do
      rpc_action :list_skill_definitions, :list
      rpc_action :create_skill_definition, :create
      rpc_action :update_skill_definition, :update
      rpc_action :destroy_skill_definition, :destroy
    end

    resource Minions.Workflow.Model do
      rpc_action :list_models, :list
      rpc_action :create_model, :create
      rpc_action :destroy_model, :destroy
    end

    resource Minions.Workflow.Ticket do
      rpc_action :list_tickets, :list
      rpc_action :ticket_status_options, :status_options
      rpc_action :ticket_cycle_options, :cycle_options
      rpc_action :ticket_team_cycle_options, :team_cycle_options
      rpc_action :set_ticket_archived, :set_archived
      rpc_action :get_tickets, :read
    end

    resource Minions.Workflow.Plan do
      rpc_action :list_plans, :list
      rpc_action :get_plan, :read, get_by: [:id]
      rpc_action :create_plan, :create
      rpc_action :configure_plan, :configure
      rpc_action :set_plan_cycles, :set_cycles
    end

    resource Minions.Workflow.Repository do
      rpc_action :list_repositories, :read
    end

    resource Minions.Workflow.ScanRoot do
      rpc_action :list_scan_roots, :read
    end

    resource Minions.Workflow.Checkout do
      rpc_action :list_checkouts, :read
    end

    resource Minions.Workflow.WorkItem do
      rpc_action :list_work_items, :read
    end

    resource Minions.Workflow.Reservation do
      rpc_action :list_reservations, :read
    end

    resource Minions.Workflow.PullRequest do
      rpc_action :list_pull_requests, :read
    end

    resource Minions.Workflow.PrReport do
      rpc_action :list_pr_reports, :read
    end

    resource Minions.Workflow.ReviewCycle do
      rpc_action :list_review_cycles, :read
    end

    resource Minions.Workflow.Event do
      rpc_action :list_workflow_events, :read
    end

    resource Minions.Workflow.Integration do
      rpc_action :list_integrations, :read
    end

    resource Minions.Workflow.Document do
      rpc_action :list_documents, :list
      rpc_action :start_document, :start
      rpc_action :delete_document, :destroy
      rpc_action :document_live_token, :live_token
    end

    resource Minions.Workflow.DocumentRevision do
      rpc_action :list_document_revisions, :history
      rpc_action :get_document_revision, :read, get_by: [:id]
      rpc_action :create_document_revision, :create
      rpc_action :autosave_document_revision, :autosave
    end

    resource Minions.Agents.Notification do
      rpc_action :list_agent_notifications_needing_attention, :needs_attention
      rpc_action :list_agent_notification_history, :history
      rpc_action :mark_agent_notification_seen, :mark_seen
      rpc_action :mark_agent_notification_unread, :mark_unread
      rpc_action :close_agent_notification, :close
    end

    resource Minions.Workflow.Reminder do
      rpc_action :list_reminders, :list
      rpc_action :create_reminder, :create
      rpc_action :snooze_reminder, :snooze
      rpc_action :edit_reminder, :edit
      rpc_action :dismiss_reminder, :dismiss
    end

    resource Minions.Workflow.Commands do
      rpc_action :agent_action, :agent_action
      rpc_action :configure_review_agent, :configure_review_agent
      rpc_action :check_pr_reviews, :check_pr_reviews
      rpc_action :refresh_linear_ticket, :refresh_linear_ticket
      rpc_action :delete_ticket, :delete_ticket
      rpc_action :set_priority, :set_priority
      rpc_action :set_owner, :set_owner
      rpc_action :reconcile_branch, :reconcile_branch
      rpc_action :user_session, :user_session
      rpc_action :update_user_profile, :update_user_profile
      rpc_action :update_idle_timeout, :update_idle_timeout
      rpc_action :update_terminal_settings, :update_terminal_settings
      rpc_action :prompt_settings, :prompt_settings
      rpc_action :update_prompt_settings, :update_prompt_settings
      rpc_action :update_pr_assessment_prompt, :update_pr_assessment_prompt
      rpc_action :refresh_settings, :refresh_settings
      rpc_action :update_refresh_settings, :update_refresh_settings
      rpc_action :tmux_settings, :tmux_settings
      rpc_action :session_settings, :session_settings
      rpc_action :update_session_settings, :update_session_settings
      rpc_action :update_tmux_settings, :update_tmux_settings
      rpc_action :configure_linear_api_key, :configure_linear_api_key
      rpc_action :configure_linear, :configure_linear
      rpc_action :configure_linear_workspace, :configure_linear_workspace
      rpc_action :browse_scan_roots, :browse_scan_roots
      rpc_action :add_scan_root, :add_scan_root
      rpc_action :update_scan_root, :update_scan_root
      rpc_action :remove_scan_root, :remove_scan_root
      rpc_action :update_checkout_comment, :update_checkout_comment
      rpc_action :rename_checkout, :rename_checkout
      rpc_action :rescan, :rescan
      rpc_action :refresh_git_state, :refresh_git_state
      rpc_action :refresh_checkout, :refresh_checkout
      rpc_action :refresh_work_item_pull_request, :refresh_work_item_pull_request
      rpc_action :remove_checkout, :remove_checkout
      rpc_action :restore_checkout, :restore_checkout
      rpc_action :browse_workspace_checkout, :browse_workspace_checkout
      rpc_action :create_workspace_checkout, :create_workspace_checkout
      rpc_action :clone_workspace_checkout, :clone_workspace_checkout
      rpc_action :prepare_workspace_checkout, :prepare_workspace_checkout
      rpc_action :add_workspace_checkout, :add_workspace_checkout
      rpc_action :start_ticket_workspace, :start_ticket_workspace
      rpc_action :create_work_item, :create_work_item
      rpc_action :add_work_item_ticket, :add_work_item_ticket
      rpc_action :remove_work_item_ticket, :remove_work_item_ticket
      rpc_action :set_primary_work_item_ticket, :set_primary_work_item_ticket
      rpc_action :reserve_checkout, :reserve_checkout
      rpc_action :reserve_linear_checkout, :reserve_linear_checkout
      rpc_action :reservation_work_items, :reservation_work_items
      rpc_action :reserve_existing_checkout, :reserve_existing_checkout
      rpc_action :release_checkout, :release_checkout
      rpc_action :prepare_branch, :prepare_branch
      rpc_action :development_helper, :development_helper
      rpc_action :transition, :transition
      rpc_action :request_reviews, :request_reviews
      rpc_action :record_review, :record_review
      rpc_action :link_pull_request, :link_pull_request
      rpc_action :branch_pull_requests, :branch_pull_requests
      rpc_action :github_accounts, :github_accounts
      rpc_action :set_review_check_harness, :set_review_check_harness
      rpc_action :antigravity_inbox, :antigravity_inbox
      rpc_action :set_github_identity, :set_github_identity
      rpc_action :choose_checkout_pull_request, :choose_checkout_pull_request
      rpc_action :sync_github, :sync_github
      rpc_action :search_linear, :search_linear
      rpc_action :linear_teams, :linear_teams
      rpc_action :linear_search_options, :linear_search_options
      rpc_action :track_linear_ticket, :track_linear_ticket
      rpc_action :linear_ticket_titles, :linear_ticket_titles
      rpc_action :pull_request_titles, :pull_request_titles
      rpc_action :recommendations, :recommendations
      rpc_action :agent_notification_health, :agent_notification_health
    end
  end

  resources do
    resource Minions.Workflow.PromptSettings
    resource Minions.Workflow.RefreshSettings
    resource Minions.Workflow.TmuxSettings
    resource Minions.Workflow.SessionSettings
    resource Minions.Agents.ShellSession
    resource Minions.Agents.Session
    resource Minions.Agents.ActionRun
    resource Minions.Agents.Notification
    resource Minions.Agents.SkillDefinition
    resource Minions.Workflow.AgentSettings
    resource Minions.Agents.Harness
    resource Minions.Workflow.ReviewCheckSettings
    resource Minions.Workflow.Model
    resource Minions.Workflow.Reminder
    resource Minions.Workflow.Ticket
    resource Minions.Workflow.Repository
    resource Minions.Workflow.ScanRoot
    resource Minions.Workflow.Checkout
    resource Minions.Workflow.WorkItem
    resource Minions.Workflow.WorkItemTicket

    resource Minions.Workflow.Plan do
      define :list_plans, action: :list
      define :get_plan, action: :read, get_by: [:id]
      define :create_plan, action: :create, args: [:name]
      define :configure_plan, action: :configure, args: [:entries, :version]
      define :set_plan_cycles, action: :set_cycles, args: [:cycles]
    end

    resource Minions.Workflow.Reservation
    resource Minions.Workflow.PullRequest
    resource Minions.Workflow.PrReport
    resource Minions.Workflow.ReviewCycle
    resource Minions.Workflow.Event
    resource Minions.Workflow.Integration
    resource Minions.Workflow.Commands
    resource Minions.Workflow.Credential
    resource Minions.Workflow.LinearConnection
    resource Minions.Workflow.Document
    resource Minions.Workflow.DocumentRevision
    resource Minions.Workflow.DocumentImage
  end
end
