defmodule Minions.Workflow.WorkingDirectory do
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  postgres do
    table "working_directories"
    repo Minions.Repo
  end

  typescript do
    type_name "WorkingDirectory"
  end

  actions do
    defaults [:read, :destroy, create: :*, update: :*]
  end

  changes do
    change Minions.Workflow.WorkingDirectory.BranchPullRequest, on: [:update]
  end

  attributes do
    uuid_primary_key :id
    attribute :pr_url, :string, public?: true
    attribute :pr_number, :integer, public?: true
    attribute :pr_title, :string, public?: true
    attribute :pr_body, :string, public?: true, constraints: [allow_empty?: true, trim?: false]
    attribute :pr_state, :string, public?: true
    attribute :pr_draft, :boolean, public?: true
    attribute :pr_review_decision, :string, public?: true
    attribute :pr_approvals, {:array, :map}, public?: true, allow_nil?: false, default: []
    attribute :pr_approval_synced_at, :utc_datetime_usec, public?: true
    attribute :pr_error, :string, public?: true
    # The PR the user chose for this branch when several match it.
    attribute :pr_choice, :integer, public?: true
    attribute :title, :string, public?: true, constraints: [min_length: 1, max_length: 120]
    # The operator's note on the directory, shown with its sessions. Quill Delta
    # JSON, or plain text from before comments were rich text. The editor limits
    # the text to 5,000 characters; formatting adds the rest.
    attribute :comment, :string, public?: true, constraints: [max_length: 50_000]
    attribute :path, :string, public?: true, allow_nil?: false
    attribute :kind, :string, public?: true, allow_nil?: false
    attribute :branch, :string, public?: true, allow_nil?: true
    attribute :dirty, :boolean, public?: true, allow_nil?: false, default: false
    # Commits on HEAD that no remote branch contains.
    attribute :local_commits, :integer,
      public?: true,
      allow_nil?: false,
      default: 0,
      constraints: [min: 0]

    # The branch tracks a remote branch that no longer exists, e.g. deleted after its PR merged.
    attribute :upstream_gone, :boolean, public?: true, allow_nil?: false, default: false

    attribute :available, :boolean, public?: true, allow_nil?: false, default: true
    attribute :error, :string, public?: true, allow_nil?: true
    attribute :last_terminal_used_at, :utc_datetime_usec, public?: true
    attribute :observed_at, :utc_datetime_usec, public?: true, allow_nil?: true
    attribute :removed_at, :utc_datetime_usec, public?: true
    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :repository, Minions.Workflow.Repository, public?: true
  end

  calculations do
    calculate :directory_sort_name,
              :string,
              expr(
                string_downcase(
                  fragment("COALESCE(?, substring(rtrim(?, '/') from '[^/]+$'))", title, path)
                )
              )
  end

  identities do
    identity :path, [:path]
  end
end
