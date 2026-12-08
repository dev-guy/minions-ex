defmodule Minions.Repo.Migrations.HarnessSettings do
  @moduledoc """
  Keys agent settings by (harness, profile) instead of a name that encodes both,
  moves the PR-assessment harness and skill to `review_check_settings`, and gives
  skills a "Runs on" list of harness keys.

  Generated with `mix ash.codegen harness_settings`, then ordered so the data moves
  run between the DDL that needs them.
  """

  use Ecto.Migration

  def up do
    alter table(:skill_definitions) do
      add(:harnesses, {:array, :text}, null: false, default: [])
    end

    alter table(:agent_settings) do
      add(:profile, :text)

      add(
        :harness_id,
        references(:harnesses,
          column: :id,
          name: "agent_settings_harness_id_fkey",
          type: :uuid,
          prefix: "public",
          on_delete: :delete_all
        )
      )
    end

    # Names were the profile, prefixed "claude_" or "antigravity_" for those
    # harnesses; Codex's had no prefix. The bare harness names were plain sessions.
    execute("""
    UPDATE agent_settings s SET
      harness_id = (SELECT id FROM harnesses WHERE key = CASE
        WHEN s.name LIKE 'claude%' THEN 'claude'
        WHEN s.name LIKE 'antigravity%' THEN 'antigravity'
        ELSE 'codex' END),
      profile = CASE
        WHEN s.name IN ('codex', 'claude', 'antigravity') THEN 'plain'
        WHEN s.name = 'claude_review_check' THEN 'review_check'
        WHEN s.name LIKE 'claude\\_%' THEN substring(s.name FROM 8)
        WHEN s.name LIKE 'antigravity\\_%' THEN substring(s.name FROM 13)
        ELSE s.name END
    """)

    # Codex assessed pull requests with gpt-5.6-sol/medium when nothing was saved.
    execute("""
    INSERT INTO agent_settings (id, name, harness_id, profile, model, effort)
    SELECT gen_random_uuid(), 'review_check', h.id, 'review_check', 'gpt-5.6-sol', 'medium'
    FROM harnesses h
    WHERE h.key = 'codex'
      AND NOT EXISTS (SELECT 1 FROM agent_settings s
                      WHERE s.harness_id = h.id AND s.profile = 'review_check')
    """)

    alter table(:agent_settings) do
      modify(:profile, :text, null: false)
      modify(:harness_id, :uuid, null: false)
    end

    drop_if_exists(unique_index(:agent_settings, [:name], name: "agent_settings_name_index"))

    create unique_index(:agent_settings, [:harness_id, :profile],
             name: "agent_settings_harness_profile_index"
           )

    create table(:review_check_settings, primary_key: false) do
      add(:name, :text, null: false, default: "default", primary_key: true)
      add(:harness, :text, null: false)
      add(:skill_path, :text)
    end

    # An unset choice meant Codex; this copies that meaning once.
    execute("""
    INSERT INTO review_check_settings (name, harness, skill_path)
    SELECT 'default',
      COALESCE((SELECT harness FROM agent_settings WHERE name = 'review_check'), 'codex'),
      (SELECT skill_path FROM agent_settings WHERE name = 'review_check')
    """)

    alter table(:agent_settings) do
      modify(:name, :text, null: true)
      modify(:model, :text, default: nil)
      remove(:skill_path)
      remove(:harness)
    end
  end

  def down do
    alter table(:agent_settings) do
      add(:harness, :text)
      add(:skill_path, :text)
      modify(:model, :text, default: "gpt-5.6-sol")
    end

    # Rows saved since have no name; rebuild it from (harness, profile).
    execute("""
    UPDATE agent_settings s SET name = CASE
      WHEN s.profile = 'plain' THEN h.key
      WHEN h.key = 'codex' THEN s.profile
      ELSE h.key || '_' || s.profile END
    FROM harnesses h WHERE h.id = s.harness_id
    """)

    execute("""
    INSERT INTO agent_settings (id, name, model, effort)
    SELECT gen_random_uuid(), 'review_check', 'gpt-5.6-sol', 'medium'
    WHERE NOT EXISTS (SELECT 1 FROM agent_settings WHERE name = 'review_check')
    """)

    execute("""
    UPDATE agent_settings SET
      harness = (SELECT harness FROM review_check_settings WHERE name = 'default'),
      skill_path = (SELECT skill_path FROM review_check_settings WHERE name = 'default')
    WHERE name = 'review_check'
    """)

    drop(table(:review_check_settings))

    drop_if_exists(
      unique_index(:agent_settings, [:harness_id, :profile],
        name: "agent_settings_harness_profile_index"
      )
    )

    drop(constraint(:agent_settings, "agent_settings_harness_id_fkey"))

    alter table(:agent_settings) do
      remove(:harness_id)
      remove(:profile)
      modify(:name, :text, null: false)
    end

    create unique_index(:agent_settings, [:name], name: "agent_settings_name_index")

    alter table(:skill_definitions) do
      remove(:harnesses)
    end
  end
end
