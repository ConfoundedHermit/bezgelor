defmodule BezgelorDb.Repo.Migrations.AddPreferredTiersToCharacterActionSets do
  use Ecto.Migration

  def change do
    alter table(:character_action_sets) do
      add :preferred_tiers, :map
    end
  end
end
