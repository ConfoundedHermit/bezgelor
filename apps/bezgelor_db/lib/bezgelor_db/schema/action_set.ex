defmodule BezgelorDb.Schema.ActionSet do
  @moduledoc """
  One action set (spec) of a character: `slots` maps an ability slot (as a
  string key) to the Spell4Base id placed there; `tiers` the tier each placed
  ability is held at (string Spell4Base key, tier 1 omitted); `preferred_tiers`
  the last accepted lower-level allocation if it differs from the saved ranks;
  `amps` the AMP
  (EldanAugmentation) ids taken; `shortcuts` the item / macro / game command
  shortcuts of the action bars (string slot key => `[shortcut_type, object_id]`).
  """
  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{}

  schema "character_action_sets" do
    belongs_to :character, BezgelorDb.Schema.Character
    field :spec_index, :integer
    field :slots, :map, default: %{}
    field :tiers, :map, default: %{}
    field :preferred_tiers, :map
    field :amps, {:array, :integer}, default: []
    field :shortcuts, :map, default: %{}

    timestamps(type: :utc_datetime)
  end

  def changeset(action_set, attrs) do
    action_set
    |> cast(attrs, [:character_id, :spec_index, :slots, :tiers, :preferred_tiers, :amps, :shortcuts])
    |> validate_required([:character_id, :spec_index])
    |> validate_number(:spec_index, greater_than_or_equal_to: 0, less_than: 4)
    |> unique_constraint([:character_id, :spec_index])
  end
end
