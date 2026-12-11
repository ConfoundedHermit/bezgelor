defmodule BezgelorWorld.Quest.Decontamination do
  @moduledoc """
  The Infected Mordesh inside the cages of Decontamination (quest 6897).

  Quest2 6897 and objective 12618 name Creature2 33019 as the victim. The
  Celestion capture places the cages (32752) but not their occupants. Use the
  captured cage origin, facing and checklist index for each scene prop. Show
  it only while the player can treat that cage. The post-treatment remains
  (36582, not spawned here) use a per-cage or objective-done gate in the client
  data (Prerequisite 14214).
  """

  alias BezgelorWorld.Quest.{Info, QuestLog}

  @world 51
  @camp 1756
  @quest 6897
  @cage 32_752
  @occupant 33_019
  @objective_index 0

  @doc "Noncombat scenery paired with the five captured cages."
  def spawn_defs(@world, defs) do
    for %{creature_id: @cage, area_id: @camp} = cage <- defs,
        cage[:quest_checklist_idx] in 0..4 do
      cage
      |> Map.take([:world_id, :area_id, :position, :rotation, :quest_checklist_idx])
      |> Map.merge(%{
        creature_id: @occupant,
        entity_type: 0,
        faction1: 171,
        faction2: 171,
        designed: true,
        scene_prop: true,
        keep_height: true
      })
    end
  end

  def spawn_defs(_world, _defs), do: []

  @doc "Index a living scene prop by unit id and cage bit for the zone's visibility gates."
  def index(%{world_id: @world, creatures: creatures}) do
    for {unit_id,
         %{
           entity: %{creature_id: @occupant},
           spawn_def: %{scene_prop: true, quest_checklist_idx: bit}
         }} <-
          creatures,
        bit in 0..4,
        into: %{},
        do: {unit_id, bit}
  end

  def index(_zone), do: %{}

  @doc "Hide treated cages' occupants for this player, or all occupants outside the objective."
  def hidden(occupants, log) do
    if QuestLog.objective_active?(log, @quest, @objective_index) do
      {:ok, %{objectives: [objective | _]}} = Info.get(@quest)
      quest = Map.fetch!(log.quests, @quest)

      for {unit_id, bit} <- occupants,
          QuestLog.checklist_bit?(quest, objective, @objective_index, bit),
          into: MapSet.new(),
          do: unit_id
    else
      occupants |> Map.keys() |> MapSet.new()
    end
  end
end
