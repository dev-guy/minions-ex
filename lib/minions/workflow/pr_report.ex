defmodule Minions.Workflow.PrReport do
  @moduledoc """
  A PR's health: the latest agent review check and the latest GitHub snapshot of its
  checks and merge conflicts. Keyed by PR URL, so a work item and a directory showing
  the same PR share one report, and a PR needs no Linear ticket to be checked.
  """
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  postgres do
    table "pr_reports"
    repo Minions.Repo
  end

  typescript do
    type_name "PrReport"
  end

  actions do
    defaults [:read, :destroy, create: :*, update: :*]
  end

  attributes do
    uuid_primary_key :id
    # https://github.com/owner/repo/pull/N, lowercased.
    attribute :url, :string, public?: true, allow_nil?: false

    # The GitHub snapshot of checks and conflicts, refreshed by sync and by checks.
    attribute :pr_health_checked_at, :utc_datetime_usec, public?: true
    attribute :pr_health_head_sha, :string, public?: true
    attribute :review_check_has_merge_conflicts, :boolean, public?: true, allow_nil?: true
    attribute :review_check_checks_passed, :boolean, public?: true, allow_nil?: true
    attribute :review_check_failed_checks, {:array, :string}, public?: true, allow_nil?: true

    # The agent's assessment of review feedback.
    attribute :review_check_status, :string, public?: true
    attribute :review_check_token, :uuid, public?: true
    attribute :review_check_started_at, :utc_datetime_usec, public?: true
    attribute :review_check_actionable, :boolean, public?: true
    attribute :review_check_reviewers, {:array, :string}, public?: true, allow_nil?: true
    attribute :review_check_text, :string, public?: true
    attribute :review_check_error, :string, public?: true
    attribute :review_check_output, :string, public?: true
    attribute :review_checked_at, :utc_datetime_usec, public?: true
    attribute :review_check_login, :string, public?: true
    attribute :review_check_head_sha, :string, public?: true
    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  identities do
    identity :url, [:url]
  end
end
