defmodule Minions.SampleSkills do
  @moduledoc "Generic skill definitions that tests create explicitly; a fresh database has none."

  def bot_review do
    %{
      "key" => "bot_review",
      "label" => "Reviews & feedback",
      "description" => "Request reviews for this checkout's PR and act on the feedback.",
      "skill" => "my-skills:bot-review",
      "template" =>
        ~S({{#reviews_are_in}}Reviews are in {{/reviews_are_in}}{{{#channel}}"channel":{{channel|json}},{{/channel}}"pr_url":{{pr.url|json}}{{^reviews_are_in}},"reviewers":{{reviewers|json}}{{/reviews_are_in}}{{#thread}},"thread":{{thread|json}}{{/thread}}}),
      "fields" => [
        %{
          "name" => "reviews_are_in",
          "label" => "Reviews are in",
          "kind" => "boolean",
          "help" => "Process the reviews already received instead of requesting new ones."
        },
        %{
          "name" => "reviewers",
          "label" => "Who should review?",
          "kind" => "multiselect",
          "required" => true,
          "options" => [
            %{"value" => "alice-dev", "label" => "Alice"},
            %{"value" => "bob-example", "label" => "Bob"}
          ],
          "show_if" => "!reviews_are_in"
        },
        %{
          "name" => "channel",
          "label" => "Slack channel",
          "kind" => "pattern",
          "pattern" => "#[a-zA-Z0-9_-]{1,80}",
          "placeholder" => "#exact-channel"
        },
        %{
          "name" => "thread",
          "label" => "Existing review thread",
          "kind" => "pattern",
          "pattern" => ~S"https://[a-zA-Z0-9-]+\.slack\.com/archives/C[A-Z0-9]+/p[0-9]+(\?\S*)?"
        }
      ],
      "requires" => ["pr"]
    }
  end

  def implement do
    %{
      "key" => "implement",
      "label" => "Implement ticket",
      "description" => "Implement the primary Linear ticket in this checkout.",
      "skill" => "my-skills:implement",
      "template" => "{{ticket.identifier}}"
    }
  end

  # Built from the checkout's branch, and refused on main.
  def branch_task do
    %{
      "key" => "branch_task",
      "label" => "Branch task",
      "skill" => "my-skills:branch-task",
      "template" => "branch={{branch|json}}",
      "branch_not" => ["main"]
    }
  end

  @doc "Imports the given skill definitions."
  def import!(skills) do
    %{"format" => "minions-skills", "version" => 1, "skills" => skills}
    |> Jason.encode!()
    |> Minions.Agents.SkillTransfer.import!([])
  end
end
