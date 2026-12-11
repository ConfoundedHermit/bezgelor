defmodule BezgelorWorld.Zone.VisibilityGates do
  @moduledoc """
  Creature2 `prerequisiteIdVisibility`: a unit that only players in a quest state see.

  Quest NPCs come in copies, one for each step of a story, at the same place: Artemis Zin
  of the Levian Bay Exo-Lab is 26072 until "The Elder Cube" (8826), and 50949 ("Post
  Q8826") from then on, whose visibility prerequisite 19189 is 8826 achieved, completed, or
  its objective done. Report 52: the owner, with 8826 not yet taken, saw both (and three
  more copies, `tools/designed_spawns/generate.py`), so the client does not hide such a
  unit by itself; the server does not send it to a player who does not meet the gate.

  Only gates the server reads from the quest log alone are applied: every condition is
  QuestState (6), QuestObjective (68), IsObjectiveActive (43), the objective progress
  types (22, 23, 33-36), or another prerequisite (11) made of those
  (`BezgelorWorld.Spell.Prerequisite`). A gate with any other condition (a level, a
  faction, a public event) is not applied and the unit stays in view, as before. Derived
  (docs/design/designed-values.md, Quests: "Quest-state copies of an NPC").

  A gate may also read the unit's own checklist bit (QuestChecklistBit, 94: the unit's
  QuestChecklistIdx in the progress of a quest's objective, `BezgelorWorld.Spell.Prerequisite`).
  Such a gate is per unit, not per creature, and it is applied (`checklist_gate/1`) when every
  bit it reads must be clear for the unit to show (NotEqual) and belongs to a checklist objective
  that counts the creature itself, its other conditions being quest conditions as above: a unit
  the player has done goes from their view. The Trapped Scanbot (25036) of "When the Gooing Gets
  Tough" (5697) has gate 9918: its bit in objective 0 clear and 5697 neither achieved nor
  completed, so a freed scanbot goes for the player who freed it (#1324) and comes back if they
  abandon the quest. The unit's own use sets its own bit (`Quest.QuestLog`), so the numbering of
  `Quest.ChecklistIndex` keeps the gate and the credit on the same bit: 20 creatures of the spawn
  data have such a gate. Left out: a gate on the bit of an objective that counts other units (26
  creatures, whose index must match the unit they stand for), a gate with a condition the server
  does not read, and a gate that shows a unit only once its bit is set (the Power Conduits of
  8785, which the step itself uses).

  The zone indexes its creatures' gates when it loads (`index/1`, the creature ids that
  have one; `checklist_index/1`, those with a gate on their own bit) and works out, for a
  player's quest log, which of its units that player does not see (`hidden/3`,
  `checklist_hidden/3`). A gated unit the player needs now, whose copy for the player's step
  the zone does not have, stays in view (`stand_ins/3`).

  A few units have no visibility prerequisite in their Creature2 row but are shown only past a
  quest step all the same (`@designed`): the unit stands for a state of the world the player has
  brought about. Each names a Prerequisite.tbl entry of quest conditions, applied as above.

    * 26859, the Levian Bay gate in front of the Exile transport ship (`BezgelorWorld.Zone.Creatures`,
      `@open_state_props`: the unit is the gate open). Prerequisite 19516 (any of): "A Daring Escape"
      (5866) completed, its objective 1 ("Use the Navigation Controls") active, or 5866 achieved:
      the player has destroyed the Exile Warbot (objective 0). No client table names 19516, so it
      is a condition of retail's server; that it gated this gate is our reading (the controls behind
      the gate are the step it opens on). Production reports 304, 532 and 739: the gate stayed shut.

    * 13659-13661 and 13662, the Cucaracha's wreck and its fires (`designed_scenery.json`): the
      rescue ship of "Contact with Thayd" (3673) is shot down after it takes off. Prerequisite 3564
      (any of): 3673 achieved or completed. The creatures carry no gate of their own; their names
      ("... - Northern Wilds - Prop") and the quest say what they stand for: our reading.

  The earlier copy of a pair can be hidden once the later copy shows: the Exo-Lab Artemis Zin,
  26072, is hidden once 50949's gate (19189: 8826 achieved, completed or its objective done) is
  met, so one copy stands. Its gate is `{:not, 19189}`. Not 5861's completion: 26072 also gives
  The Elder Cube (8826), which needs 5861 completed, so hiding her at 5861 would remove the giver
  before the quest can be taken (report 1343).

  A unit can also be shown only from one step of a quest on (`{:from_step, quest, index}`: while that
  objective is the player's current step, and while the quest is achieved, until it is handed in):

    * 47728, the second Greenbough Guardian of "Journey to Woodhaven" (6805): the Guardian that waits at
      Woodhaven, the target of the third step, 11579 (TargetGroup 7658, whose only member it is), which
      comes after climbing onto the first Guardian. Its row has no visibility prerequisite and no quest;
      its designed spawn stood at the marker from the start (reports 538, 591, 1187, 1616). It shows
      while 11579 is the current step and stays once the quest is achieved, until the hand-in, so it
      does not vanish under a rider. `config :bezgelor_world, step_gates_off: [47728]` turns it off.

  A unit can also be shown only while a quest is held, or while one objective is the player's
  current step (`@step_gates`: `{:quest_held, quest}`, or `{:objective_active, quest, index}`, read
  as IsObjectiveActive is):

    * 59643, the Harmonious Portal of "Power Uncorrupts" (9068, bez-933): the portal stands at the
      Terrace of Harmony while the quest is held (accepted or achieved, not yet handed in), so it is
      still there once step 16347 ("Enter the Harmonious Portal") is credited on arrival (a place
      objective, `ObjectiveRules.location_objective?/1`). Its row has no visibility prerequisite, so
      the gate is this one (`designed_spawns.json`, rule `portal_link`).
    * 31923, Brinlanya Moonstone of "Data Loss" (6810): her kill (11573) comes after "Recover the stolen
      data" (11572), and the stolen data (31924) is offered only while no 31923 is within 128 m
      (its `prerequisiteIdAnimState` 11604, CreatureWithinDistance not equal). Her designed spawn stands
      on the step's shared marker (WorldLocation2 24587), 3 m from the data, so the data was never
      offered while she lived (reports 463, 525, 652, 1687, 1688). Shown from the recovery on; that she
      arrives then is our reading. `config :bezgelor_world, step_gates_off: [31923]` turns it off.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Spell.Prerequisite

  @accepted 1
  @achieved 2
  @quest_types [6, 68, 43, 22, 23, 33, 34, 35, 36]
  @checklist_bit 94
  @not_equal 2
  @nested 11
  @max_depth 4
  @designed %{
    # The earlier Exo-Lab Artemis Zin: hidden once 50949's gate (19189) is met (one copy stands).
    26_072 => {:not, 19_189},
    26_859 => 19_516,
    13_659 => 3564,
    13_660 => 3564,
    13_661 => 3564,
    13_662 => 3564
  }
  @step_gates %{
    31_923 => {:objective_active, 6810, 1},
    # The Harmonious Portal of Power Uncorrupts (bez-933): shown while the quest is held.
    59_643 => {:quest_held, 9068},
    # The second Greenbough Guardian of Journey to Woodhaven: from its step (11579, index 2) on.
    47_728 => {:from_step, 6805, 2}
  }
  # Designed gates whose unit is a prop's open look (the Levian Bay gate).
  @shut_props [26_859]

  @doc "Is `creature_id` a unit with a designed gate (`@designed` in the moduledoc)?"
  @spec designed?(non_neg_integer() | nil) :: boolean()
  def designed?(creature_id), do: Map.has_key?(@designed, creature_id)

  @doc """
  Is `creature_id` a prop whose unit is its open look (the Levian Bay gate)? Hidden means shut, so
  `/c why` says it stays shut (`BezgelorWorld.Why.Hidden`).
  """
  @spec shut_prop?(non_neg_integer() | nil) :: boolean()
  def shut_prop?(creature_id), do: creature_id in @shut_props

  @doc "The gate of each creature id of `zone_creatures` that has one the server applies: `%{creature_id => prerequisite_id}`."
  @spec index(map()) :: %{non_neg_integer() => non_neg_integer() | tuple()}
  def index(%{creatures: creatures}) do
    creatures
    |> Map.values()
    |> Enum.map(&creature_id/1)
    |> Enum.uniq()
    |> Enum.flat_map(fn id ->
      case gate(id) do
        nil -> []
        prerequisite -> [{id, prerequisite}]
      end
    end)
    |> Map.new()
  end

  def index(_zone_creatures), do: %{}

  @doc "The visibility prerequisite of Creature2 `creature_id` when the server applies it (see the moduledoc), else nil."
  @spec gate(non_neg_integer() | nil) ::
          non_neg_integer()
          | {:objective_active, non_neg_integer(), non_neg_integer()}
          | {:quest_held, non_neg_integer()}
          | {:from_step, non_neg_integer(), non_neg_integer()}
          | {:not, non_neg_integer()}
          | nil
  def gate(creature_id) when is_map_key(@designed, creature_id),
    do: Map.fetch!(@designed, creature_id)

  def gate(creature_id) when is_map_key(@step_gates, creature_id) do
    if creature_id in Application.get_env(:bezgelor_world, :step_gates_off, []),
      do: nil,
      else: Map.fetch!(@step_gates, creature_id)
  end

  def gate(creature_id) when is_integer(creature_id) do
    with {:ok, row} <- Store.get_creature_full(creature_id),
         id when is_integer(id) and id > 0 <- Map.get(row, :prerequisiteIdVisibility),
         true <- quest_only?(id, @max_depth) do
      id
    else
      _ -> nil
    end
  rescue
    ArgumentError -> nil
  end

  def gate(_creature_id), do: nil

  @doc """
  The visibility prerequisite of Creature2 `creature_id` when it reads the unit's own checklist bit
  and the server applies it per unit (see the moduledoc), else nil.
  """
  @spec checklist_gate(non_neg_integer() | nil) :: non_neg_integer() | nil
  def checklist_gate(creature_id) when is_integer(creature_id) do
    with {:ok, row} <- Store.get_creature_full(creature_id),
         id when is_integer(id) and id > 0 <- Map.get(row, :prerequisiteIdVisibility),
         {:ok, entry} <- Store.get_prerequisite(id),
         conditions = conditions(entry),
         true <- Enum.any?(conditions, &match?({@checklist_bit, _, _, _}, &1)),
         true <- Enum.all?(conditions, &own_bit_or_quest?(&1, creature_id)) do
      id
    else
      _ -> nil
    end
  rescue
    ArgumentError -> nil
  end

  def checklist_gate(_creature_id), do: nil

  defp conditions(entry) do
    for i <- 0..2,
        type = Map.get(entry, :"prerequisiteTypeId#{i}", 0),
        type != 0,
        do:
          {type, Map.get(entry, :"prerequisiteComparisonId#{i}", 0),
           Map.get(entry, :"objectId#{i}", 0), Map.get(entry, :"value#{i}", 0)}
  end

  # A bit that must be clear, of a checklist objective that counts the creature; or a quest condition.
  defp own_bit_or_quest?({@checklist_bit, @not_equal, quest_id, index}, creature_id) do
    with {:ok, info} <- Info.get(quest_id),
         %{} = objective <- Enum.at(info.objectives, index) do
      Info.checklist?(objective) and names?(objective, creature_id)
    else
      _ -> false
    end
  end

  defp own_bit_or_quest?({@checklist_bit, _comparison, _quest_id, _index}, _creature_id),
    do: false

  defp own_bit_or_quest?({type, _comparison, _object, _value}, _id) when type in @quest_types,
    do: true

  defp own_bit_or_quest?({@nested, _comparison, nested, _value}, _id),
    do: quest_only?(nested, @max_depth - 1)

  defp own_bit_or_quest?(_condition, _creature_id), do: false

  @doc "The checklist gate (`checklist_gate/1`) of each creature id of `zone_creatures` that has one."
  @spec checklist_index(map()) :: %{non_neg_integer() => non_neg_integer()}
  def checklist_index(%{creatures: creatures}) do
    for id <- creatures |> Map.values() |> Enum.map(&creature_id/1) |> Enum.uniq(),
        gate = checklist_gate(id),
        gate != nil,
        into: %{},
        do: {id, gate}
  end

  def checklist_index(_zone_creatures), do: %{}

  @doc """
  The units of `zone_creatures` a player with quest log `log` does not see by their checklist gate
  (`checklist_index/1`): the gate read with the unit's own index, as ServerEntityCreate sends it
  (its spawn's, 0 when it has none; none from 32 up).
  """
  @spec checklist_hidden(map(), map(), struct()) :: MapSet.t()
  def checklist_hidden(%{creatures: creatures}, gates, %QuestLog{} = log)
      when map_size(gates) > 0 do
    for {unit_id, creature} <- creatures,
        gate = Map.get(gates, creature_id(creature)),
        gate != nil,
        not Prerequisite.met?(gate, %{quests: log, checklist_idx: checklist_idx(creature)}),
        into: MapSet.new(),
        do: unit_id
  end

  def checklist_hidden(_zone_creatures, _gates, _log), do: MapSet.new()

  defp checklist_idx(creature) do
    case Map.get(Map.get(creature, :spawn_def) || %{}, :quest_checklist_idx) || 0 do
      idx when is_integer(idx) and idx >= 0 and idx < 32 -> idx
      _ -> nil
    end
  end

  @doc """
  Can the server read prerequisite `id` from a quest log alone (the condition types above,
  nested up to #{@max_depth} deep)? `Zone.PortalPads` reads a pad's look by the same test.
  """
  @spec quest_gate?(non_neg_integer()) :: boolean()
  def quest_gate?(id) when is_integer(id) and id > 0, do: quest_only?(id, @max_depth)
  def quest_gate?(_id), do: false

  @doc "Does a player with quest log `log` see units of a creature whose gate is `prerequisite`?"
  @spec shown?(
          non_neg_integer()
          | {:objective_active, non_neg_integer(), non_neg_integer()}
          | {:quest_held, non_neg_integer()}
          | {:from_step, non_neg_integer(), non_neg_integer()}
          | {:not, non_neg_integer()},
          struct()
        ) :: boolean()
  # The earlier copy of a unit, shown while the later copy's prerequisite is not met.
  def shown?({:not, prerequisite}, log), do: not shown?(prerequisite, log)

  def shown?({:objective_active, quest_id, index}, log),
    do: match?(%QuestLog{}, log) and QuestLog.objective_active?(log, quest_id, index)

  # From a step on: that objective is the current one, or the quest is achieved (not yet handed in).
  def shown?({:from_step, quest_id, index}, log),
    do:
      match?(%QuestLog{}, log) and
        (QuestLog.objective_active?(log, quest_id, index) or
           QuestLog.quest_state(log, quest_id) == @achieved)

  # Held: accepted, or achieved and not yet handed in (completed, 3, is no longer held).
  def shown?({:quest_held, quest_id}, log),
    do:
      match?(%QuestLog{}, log) and
        QuestLog.quest_state(log, quest_id) in [@accepted, @achieved]

  def shown?(prerequisite, log), do: Prerequisite.met?(prerequisite, %{quests: log})

  @doc """
  The units of `zone_creatures` a player with quest log `log` does not see: those of a
  creature in `gates` (`index/1`) whose gate the log does not meet, unless the creature
  stands in for a copy the zone does not have (`stand_ins/3`).
  """
  @spec hidden(map(), map(), struct()) :: MapSet.t()
  def hidden(_zone_creatures, gates, _log) when map_size(gates) == 0, do: MapSet.new()

  def hidden(%{creatures: creatures}, gates, log) do
    gated_out =
      for {id, prerequisite} <- gates, not shown?(prerequisite, log), into: MapSet.new(), do: id

    if MapSet.size(gated_out) == 0 do
      MapSet.new()
    else
      present =
        for {_unit_id, creature} <- creatures,
            id = creature_id(creature),
            id != nil,
            into: MapSet.new(),
            do: id

      out =
        MapSet.difference(
          gated_out,
          stand_ins(gated_out, MapSet.difference(present, gated_out), log)
        )

      for {unit_id, creature} <- creatures,
          MapSet.member?(out, creature_id(creature)),
          into: MapSet.new(),
          do: unit_id
    end
  end

  @doc """
  The creatures of `hidden_ids` (gated out for quest log `log`) that the player needs now and
  that no creature of `shown_ids` (the zone's others) can serve: a receiver of a quest the
  player has achieved (unless the communicator takes it in), or a creature an open objective of
  an accepted quest names (`Quest.ObjectiveRules.matches?/3`, as a kill, a use or a talk).

  A gate shows the copy of an NPC for one step of a story, and the next step's copy takes over
  (Sergeant Kormak of Tremor Ridge is 16664 until "He's the Brains" 3765 is achieved, then 21263,
  who takes it in). Where the zone does not have the copy for the player's step (the captured
  world has no spawn of 21263, nor of 53295, Rogum's escort copy for "Touring Woodhaven" 9087),
  the copy it has stands in for it, as it did before the gates were applied, so the step can
  still be done. Designed (docs/design/designed-values.md, Quests:
  "Quest-state copies of an NPC").
  """
  @spec stand_ins(MapSet.t(), MapSet.t(), struct()) :: MapSet.t()
  def stand_ins(hidden_ids, shown_ids, log) do
    active = QuestLog.active(log)

    receivers =
      for %{id: quest_id, state: @achieved} <- active,
          {:ok, info} <- [Info.get(quest_id)],
          not Info.communicator_received?(info),
          ids = Relations.receivers(quest_id),
          not Enum.any?(ids, &MapSet.member?(shown_ids, &1)),
          id <- ids,
          MapSet.member?(hidden_ids, id),
          do: id

    targets =
      for %{id: quest_id, state: @accepted} <- active,
          {:ok, info} <- [Info.get(quest_id)],
          {objective, index} <- Enum.with_index(info.objectives),
          QuestLog.objective_active?(log, quest_id, index),
          needed = Enum.filter(hidden_ids, &names?(objective, &1)),
          needed != [],
          not Enum.any?(shown_ids, &names?(objective, &1)),
          id <- needed,
          do: id

    MapSet.new(receivers ++ targets)
  end

  defp names?(objective, creature_id) do
    groups = Relations.target_groups(creature_id)

    Enum.any?(
      [:kill, :activate, :interact],
      &ObjectiveRules.matches?(objective, {&1, creature_id}, groups)
    )
  end

  defp quest_only?(_id, 0), do: false

  defp quest_only?(id, depth) do
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        conditions =
          for i <- 0..2,
              type = Map.get(entry, :"prerequisiteTypeId#{i}", 0),
              type != 0,
              do: {type, Map.get(entry, :"objectId#{i}", 0)}

        conditions != [] and
          Enum.all?(conditions, fn
            {type, _object} when type in @quest_types -> true
            {@nested, nested} -> quest_only?(nested, depth - 1)
            _ -> false
          end)

      :error ->
        false
    end
  end

  @doc """
  The units of `zone_creatures` limited to one faction, `%{unit_id => faction_id}`: the derived
  returns of the one-way ships (`BezgelorWorld.TransportShips` entries with a faction). The zone
  indexes them when it loads.
  """
  @spec faction_limited(map()) :: %{non_neg_integer() => non_neg_integer()}
  def faction_limited(%{creatures: creatures}) do
    for {unit_id, creature} <- creatures,
        id = creature_id(creature),
        id != nil,
        %{faction: faction} <- [BezgelorWorld.TransportShips.get(id)],
        into: %{},
        do: {unit_id, faction}
  end

  def faction_limited(_zone_creatures), do: %{}

  @doc """
  The units of `limited` (`faction_limited/1`) a player of `faction_id` does not see: those of
  the other faction. The client draws some of them for both factions (44777 has no prerequisite
  at all; 70780 and 70781 are drawn for both, dim for one), so the server does not send them.
  A player of no known faction is shown everything, as before.
  """
  @spec faction_hidden(map(), non_neg_integer() | nil) :: MapSet.t()
  def faction_hidden(limited, faction_id) when is_integer(faction_id) do
    for {unit_id, faction} <- limited, faction != faction_id, into: MapSet.new(), do: unit_id
  end

  def faction_hidden(_limited, _faction_id), do: MapSet.new()

  defp creature_id(%{entity: %{creature_id: id}}) when is_integer(id), do: id
  defp creature_id(_creature), do: nil
end
