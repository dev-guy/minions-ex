defmodule Minions.Repo.Migrations.AddHarnesses do
  @moduledoc """
  Adds harnesses (Claude, Codex, Antigravity) as rows, keys models by harness instead
  of vendor, and stores each user's fullscreen choice as a list of harness keys.

  Generated with `mix ash.codegen add_harnesses`, then ordered so the seed rows and
  the data moves run between the DDL that needs them.
  """

  use Ecto.Migration

  def up do
    alter table(:action_runs) do
      modify(:agent, :text, default: nil)
    end

    create table(:harnesses, primary_key: false) do
      add(:id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true)
      add(:key, :text, null: false)
      add(:label, :text, null: false)
      add(:adapter, :text, null: false)
      add(:executable, :text, null: false)
      add(:enabled, :boolean, null: false, default: true)
      add(:position, :bigint, null: false, default: 0)
      add(:default_model, :text)
      add(:default_effort, :text, null: false)
      add(:efforts, {:array, :text}, null: false)
      add(:skill_prefix, :text, null: false)
      add(:color, :text, null: false)

      add(:inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
      )

      add(:updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
      )
    end

    create unique_index(:harnesses, [:key], name: "harnesses_unique_key_index")

    # Antigravity has no default model: its launch dialog asks for one, and the
    # first launch adds it to the list. Its menu item is greyed out until agy is
    # installed.
    execute("""
    INSERT INTO harnesses
      (key, label, adapter, executable, enabled, position, default_model,
       default_effort, efforts, skill_prefix, color)
    VALUES
      ('claude', 'Claude', 'claude', 'claude', true, 1, 'claude-opus-5-5',
       'medium', ARRAY['low','medium','high','xhigh','max'], '/', 'amber'),
      ('codex', 'Codex', 'codex', 'codex', true, 2, 'gpt-6.1-sol',
       'high', ARRAY['low','medium','high','xhigh','max','ultra'], '$', 'blue'),
      ('antigravity', 'Antigravity', 'antigravity', 'agy', true, 3, NULL,
       'medium', ARRAY['low','medium','high','xhigh','max'], '/', 'teal')
    """)

    alter table(:models) do
      add(
        :harness_id,
        references(:harnesses,
          column: :id,
          name: "models_harness_id_fkey",
          type: :uuid,
          prefix: "public",
          on_delete: :restrict
        )
      )
    end

    execute("""
    UPDATE models m SET harness_id = h.id
    FROM model_vendors v, harnesses h
    WHERE m.vendor_id = v.id
      AND h.key = CASE v.name WHEN 'Anthropic' THEN 'claude' ELSE 'codex' END
    """)

    alter table(:models) do
      modify(:harness_id, :uuid, null: false)
    end

    drop_if_exists(unique_index(:models, [:name], name: "models_unique_name_index"))
    create unique_index(:models, [:harness_id, :name], name: "models_unique_name_index")

    alter table(:models) do
      remove(:vendor_id)
    end

    drop(table(:model_vendors))

    alter table(:users) do
      add(:fullscreen_harnesses, {:array, :text}, null: false, default: [])
    end

    execute("""
    UPDATE users SET fullscreen_harnesses = array_remove(ARRAY[
      CASE WHEN codex_fullscreen THEN 'codex' END,
      CASE WHEN claude_fullscreen THEN 'claude' END], NULL)
    """)

    alter table(:users) do
      remove(:codex_fullscreen)
      remove(:claude_fullscreen)
    end
  end

  def down do
    alter table(:users) do
      add(:claude_fullscreen, :boolean, null: false, default: false)
      add(:codex_fullscreen, :boolean, null: false, default: false)
    end

    execute("""
    UPDATE users SET
      codex_fullscreen = 'codex' = ANY(fullscreen_harnesses),
      claude_fullscreen = 'claude' = ANY(fullscreen_harnesses)
    """)

    alter table(:users) do
      remove(:fullscreen_harnesses)
    end

    create table(:model_vendors, primary_key: false) do
      add(:id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true)
      add(:name, :text, null: false)
    end

    create unique_index(:model_vendors, [:name], name: "model_vendors_unique_name_index")
    execute("INSERT INTO model_vendors (name) VALUES ('OpenAI'), ('Anthropic')")

    alter table(:models) do
      add(
        :vendor_id,
        references(:model_vendors,
          column: :id,
          name: "models_vendor_id_fkey",
          type: :uuid,
          prefix: "public",
          on_delete: :delete_all
        )
      )
    end

    # Vendors know only Claude's and Codex's models; a name listed under both keeps one.
    execute("""
    DELETE FROM models
    WHERE harness_id NOT IN (SELECT id FROM harnesses WHERE key IN ('claude', 'codex'))
    """)

    execute("""
    DELETE FROM models m USING harnesses h
    WHERE m.harness_id = h.id AND h.key = 'claude'
      AND EXISTS (SELECT 1 FROM models o JOIN harnesses oh ON oh.id = o.harness_id
                  WHERE oh.key = 'codex' AND o.name = m.name)
    """)

    execute("""
    UPDATE models m SET vendor_id = v.id
    FROM harnesses h, model_vendors v
    WHERE m.harness_id = h.id
      AND v.name = CASE h.key WHEN 'claude' THEN 'Anthropic' ELSE 'OpenAI' END
    """)

    alter table(:models) do
      modify(:vendor_id, :uuid, null: false)
    end

    drop(constraint(:models, "models_harness_id_fkey"))
    drop_if_exists(unique_index(:models, [:harness_id, :name], name: "models_unique_name_index"))

    alter table(:models) do
      remove(:harness_id)
    end

    create unique_index(:models, [:name], name: "models_unique_name_index")

    drop_if_exists(unique_index(:harnesses, [:key], name: "harnesses_unique_key_index"))
    drop(table(:harnesses))

    alter table(:action_runs) do
      modify(:agent, :text, default: "codex")
    end
  end
end
