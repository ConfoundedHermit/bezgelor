defmodule BezgelorData.CreatureVisualEffects do
  @moduledoc """
  The lasting visual effects a creature is shown with right after it is
  created (ServerSpellVisualListAdd): VisualEffect ids per Creature2 id, from
  `priv/data/creature_visual_effects.json`. A creature without an entry shows
  none. Read once.
  """

  @file_name "creature_visual_effects.json"

  # The Dominion Reserves clones use Creature2ActionSet 503, whose actions
  # attach these two persistent hologram visuals. These are not capture rows.
  @projection_effects %{
    29_398 => [12_398, 12_401],
    29_400 => [12_398, 12_401],
    29_401 => [12_398, 12_401]
  }

  @doc "The VisualEffect ids of a Creature2 id (`[]` when it has none)."
  @spec get(non_neg_integer() | nil) :: [pos_integer()]
  def get(creature_id) when is_integer(creature_id), do: Map.get(all(), creature_id, [])
  def get(_creature_id), do: []

  @doc "Every entry: `%{creature_id => [visual_effect_id]}`."
  @spec all() :: %{non_neg_integer() => [pos_integer()]}
  def all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        all = load()
        :persistent_term.put({__MODULE__, :all}, all)
        all

      all ->
        all
    end
  end

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    captured =
      with {:ok, body} <- File.read(path),
           {:ok, %{"creature_visual_effects" => rows}} <- Jason.decode(body) do
        for {id, effects} <- rows,
            {creature, ""} <- [Integer.parse(id)],
            is_list(effects),
            into: %{},
            do: {creature, effects}
      else
        _ -> %{}
      end

    Map.merge(@projection_effects, captured)
  end
end
