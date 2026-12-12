defmodule BezgelorWorld.Quest.Info do
  @moduledoc """
  Static quest data, ported from NexusForever `QuestInfo` and
  `QuestObjectiveInfo`: a Quest2 entry with its objectives (QuestObjective),
  prerequisite quests and rewards (Quest2Reward), plus the reward formulas.

  Quest2 column names are the client table's (`preq_level`, `objective01`, ...);
  NexusForever's names are in the comments.
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.DesignedCalls

  @type objective :: %{
          optional(:quest_worlds) => [non_neg_integer()],
          optional(:zones) => [non_neg_integer()],
          id: non_neg_integer(),
          type: non_neg_integer(),
          data: non_neg_integer(),
          count: non_neg_integer(),
          flags: non_neg_integer(),
          target_group: non_neg_integer(),
          locations: [non_neg_integer()],
          direction: [non_neg_integer()]
        }

  @type t :: %__MODULE__{
          id: non_neg_integer(),
          entry: map(),
          objectives: [objective()],
          prerequisite_quests: [non_neg_integer()],
          rewards: %{non_neg_integer() => map()}
        }

  defstruct [:id, :entry, objectives: [], prerequisite_quests: [], rewards: %{}]

  # Quest2 columns for NexusForever's arrays.
  @objective_keys [
    :objective0,
    :objective01,
    :objective02,
    :objective03,
    :objective04,
    :objective05
  ]
  @prerequisite_keys [:preq_quest0, :preq_quest01, :preq_quest02]
  @pushed_item_keys [
    {:pushed_itemId0, :pushed_itemCount0},
    {:pushed_itemId01, :pushed_itemCount01},
    {:pushed_itemId02, :pushed_itemCount02},
    {:pushed_itemId03, :pushed_itemCount03},
    {:pushed_itemId04, :pushed_itemCount04},
    {:pushed_itemId05, :pushed_itemCount05}
  ]

  # QuestFlags / Quest2 flags tested by NexusForever QuestInfo.
  @flag_auto_complete 0x0001
  @flag_communicator_received 0x0008
  # Read by the client: the quest is handed in from the call that closes it (see call_turn_in?/1).
  @flag_call_turn_in 0x10000
  # Not in NexusForever: read by the client (see needs_mention?/1 and retakeable?/1).
  @flag_retakeable 0x0020
  @flag_needs_mention 0x0400
  @flag_cannot_abandon 0x4000
  @flag_cannot_abandon_when_achieved 0x8000
  @flag_contract 0x80000

  # QuestObjectiveFlags
  @objective_sequential 0x0002
  @objective_hidden 0x0008
  @objective_optional 0x0020
  @objective_unknown_0200 0x0200

  @indicator_keys [
    :worldLocationsIdIndicator00,
    :worldLocationsIdIndicator01,
    :worldLocationsIdIndicator02,
    :worldLocationsIdIndicator03
  ]

  # QuestObjectiveType values whose progress is "dynamic" (per mille).
  @dynamic_types [2, 8, 15, 16, 46]

  @doc """
  Quest info for a Quest2 id: the one built at boot (`warm/0`), else built from the tables.
  """
  @spec get(non_neg_integer()) :: {:ok, t()} | :error
  def get(quest_id) do
    case kept() do
      %{^quest_id => info} -> {:ok, info}
      _ -> build(quest_id)
    end
  end

  @doc """
  Build every quest's info once and keep them. The infos are made of static data, and reading
  one from `:persistent_term` copies nothing (an ETS table would copy the Quest2 row on every
  read and gain nothing). They are put all together, at boot; no call puts one at a time.
  """
  @spec warm() :: :ok
  def warm do
    if :persistent_term.get({__MODULE__, :all}, nil) == nil and event_direction_places?() do
      infos =
        for row <- Store.list(:quests),
            id = Map.get(row, :id) || Map.get(row, :ID),
            {:ok, info} <- [build(id)],
            into: %{},
            do: {id, info}

      # Static data not loaded yet: don't keep.
      if infos != %{}, do: :persistent_term.put({__MODULE__, :all}, infos)
    end

    :ok
  end

  @doc "Drop the kept infos (after reloading static data)."
  def reset do
    :persistent_term.erase({__MODULE__, :all})
    :ok
  end

  # The kept infos were built with the event direction places on; with the switch off every
  # info is built afresh.
  defp kept do
    if event_direction_places?(), do: :persistent_term.get({__MODULE__, :all}, %{}), else: %{}
  end

  defp event_direction_places?,
    do: Application.get_env(:bezgelor_world, :event_direction_places, true) == true

  defp build(quest_id) do
    with {:ok, stored} <- Store.get_quest(quest_id) do
      # A designed call can replace columns of its quest (DesignedCalls.quest_overrides/0).
      entry = Map.merge(stored, Map.get(DesignedCalls.quest_overrides(), quest_id, %{}))

      objectives =
        for key <- @objective_keys,
            id = Map.get(entry, key, 0),
            id != 0,
            {:ok, o} <- [Store.get_quest_objective(id)] do
          %{
            id: o.id,
            # The quest this objective belongs to, for rules that read the quest
            # (the accepted quest's items, a plan for the objective).
            quest_id: quest_id,
            type: Map.get(o, :type, 0),
            data: Map.get(o, :data, 0),
            count: Map.get(o, :count, 0),
            flags: Map.get(o, :flags, 0),
            # QuestObjective targetGroupIdRewardPane: the TargetGroup of the
            # creatures the objective is about (when `data` doesn't name them).
            target_group: Map.get(o, :targetGroupIdRewardPane, 0),
            # worldLocationsIdIndicator00-03: WorldLocation2 map markers.
            locations: for(k <- @indicator_keys, l = Map.get(o, k, 0), l != 0, do: l)
          }
          |> put_dark_moodie_magic_fight()
          |> put_direction(o)
          |> put_designed_area()
          |> put_reputation_faction(entry)
        end

      objectives = put_quest_worlds(objectives, entry)

      rewards =
        quest_id
        |> Store.get_quest_rewards()
        |> Map.new(fn r -> {r.id, r} end)

      {:ok,
       %__MODULE__{
         id: quest_id,
         entry: entry,
         objectives: objectives,
         prerequisite_quests:
           for(k <- @prerequisite_keys, q = Map.get(entry, k, 0), q != 0, do: q),
         rewards: rewards
       }}
    end
  end

  # Dark Moodie Magic (5501) names the unrelated Skullcano event 148. Its own TargetGroup 7690
  # names the two Ancient Skeletons in the catacombs. Credit the final skeleton from the local
  # script instead. Keep the client objective ID, marker, flags, and count.
  defp put_dark_moodie_magic_fight(
         %{quest_id: 5501, id: 16_341, type: 25, data: 148} = objective
       ),
       do: %{objective | type: 2, data: 23_790, target_group: 0}

  defp put_dark_moodie_magic_fight(objective), do: objective

  # QuestObjective questDirectionId: the client's direction arrow for the objective, a QuestDirection of
  # QuestDirectionEntry rows, each a WorldLocation2 in a WorldZone (zone 0 = anywhere else). While the
  # player is in an entry's zone the arrow points at its location, so an entry is the next stop from its
  # zone; for "Look for Researcher Martinus" they are the lab's depths where he stands, its corridors, the
  # hillside door and the hillside. `direction` is those WorldLocation2 ids in the table's order. An
  # EnterArea (22) or data-less ActivateEntity objective without a map marker of its own (35 and 51 rows)
  # is placed at the first one, a reading that holds for the quests we can check against their text
  # (docs/design/designed-values.md, Quests).
  @enter_area 22
  @activate_entity 5

  defp put_direction(o, row) do
    direction = Store.quest_direction_locations(Map.get(row, :questDirectionId, 0))
    o = Map.put(o, :direction, direction)

    cond do
      direction != [] and absent_event_place?(o, row) ->
        Map.put(o, :locations, [hd(direction) | o.locations])

      o.locations != [] or direction == [] ->
        o

      place_by_direction?(o) ->
        Map.put(
          o,
          :locations,
          direction |> Enum.take(1) |> Enum.map(&BezgelorWorld.Teleporters.beyond/1)
        )

      # An ActivateEntity whose `data` is a trigger volume (`ObjectiveRules.volume_data?/1`) is placed
      # the same way and done there (`volume_area`, read by `ObjectiveRules.location_objective?/1`).
      BezgelorWorld.Quest.ObjectiveRules.volume_data?(o) ->
        o
        |> Map.put(
          :locations,
          direction |> Enum.take(1) |> Enum.map(&BezgelorWorld.Teleporters.beyond/1)
        )
        |> Map.put(:volume_area, true)

      true ->
        o
    end
  end

  # An EnterArea still without a place gets the designed one (`Quest.DesignedAreas`, #400): map markers
  # (WorldLocation2 ids, so the objective is placed like one with its own markers) and/or the zones
  # whose entry completes it (`zones`).
  defp put_designed_area(%{type: @enter_area, locations: []} = o) do
    case BezgelorWorld.Quest.DesignedAreas.get(o.id) do
      nil -> o
      area -> o |> Map.put(:locations, area.world_locations) |> Map.put(:zones, area.zones)
    end
  end

  # A designed place added to an objective that has markers of its own (`"also": true`).
  defp put_designed_area(%{type: @enter_area, locations: locations} = o) do
    case BezgelorWorld.Quest.DesignedAreas.get(o.id) do
      # `travel_locations`: where `/c tp next` goes. Only the designed places, not the markers that
      # stand high above the ground (Spatial Anomaly 5684), whichever is nearer to the player. A record
      # that adds only zones (Metal Maw Prime 5827, #1609) leaves it to the objective's own markers.
      %{also: true} = area ->
        o
        |> Map.put(:locations, area.world_locations ++ locations)
        |> put_travel_locations(area.world_locations)
        |> Map.put(:columns, area.columns)
        |> Map.put(:zones, Map.get(o, :zones, []) ++ area.zones)

      # `"replace": true`: the designed places instead of the objective's own markers.
      %{replace: true} = area ->
        Map.put(o, :locations, area.world_locations)

      _ ->
        o
    end
  end

  # A scripted ActivateEntity that names nothing to use and has no place: done by being at its designed
  # place, as one with a map marker is (the SuperMall's "see all there is to see").
  defp put_designed_area(%{type: @activate_entity, data: 0, target_group: 0, locations: []} = o) do
    case BezgelorWorld.Quest.DesignedAreas.get(o.id) do
      nil -> o
      area -> Map.put(o, :locations, area.world_locations)
    end
  end

  defp put_designed_area(o), do: o

  defp put_travel_locations(o, []), do: o
  defp put_travel_locations(o, ids), do: Map.put(o, :travel_locations, ids)

  # A CompleteEvent (25) objective whose event cannot run in the marker's world, because it is missing from
  # PublicEvent.tbl or its row belongs to another world, is stood in for by its place
  # (`ObjectiveRules.event_stand_in?/1`). When its QuestDirection's first entry lies in a sub-zone of the
  # marker's world (a WorldZone, not 0 = anywhere), that entry is where the event would run, and it is a
  # place of the objective as well as the marker: the marker is often the door of the building the event is
  # in. "Defeat Exo-Lab security measures" (Last One In, Shut the Door 4853): QuestObjective 6751 (event 97,
  # not in the table) and 6852 (event 98, "Defend the Generator!" of world 1260) have the marker
  # WorldLocation2 37190 at the Exo-Lab's entrance; their QuestDirections 86 and 87 begin with entries 123
  # and 124 in WorldZone 19, at WorldLocation2 13337 and 13338 beside the first and the second console, about
  # 178 m away (reports 284, 1097, 1632, 1699, 1787, 1789 for the first, 1998 for the second). Of the data's
  # 152 CompleteEvent rows this adds a place to 6751, 9988 (Element of Surprise 6471: the Dustrunner's main
  # hold, under the crash-site marker) and 14337 (0.1 m from its marker), whose events are missing, and to
  # 6852, 9513 (Element of Surprise 6179, event 228 of world 1629), 10335 (Fall of the Bladevault Keeper,
  # event 300 of Crimelords of Whitevale) and 14619 (Come Out and Play 8095, event 445 of Hycrest
  # Insurrection), whose events are another world's. An event of the marker's own world keeps the marker
  # only (13973, event 397). For an event that runs for the quest (a definition it is served by) the place
  # does nothing: the objective is then no place. The stand-in is designed (docs/design/designed-values.md,
  # Quests); `config :bezgelor_world, event_direction_places: false` turns the added place off.
  @complete_event 25

  defp absent_event_place?(
         %{type: @complete_event, data: event, locations: [marker | _] = locations},
         row
       )
       when is_integer(event) and event > 0 do
    with true <- Application.get_env(:bezgelor_world, :event_direction_places, true),
         {:ok, direction} <- Store.get(:quest_directions, Map.get(row, :questDirectionId, 0)),
         {:ok, entry} <-
           Store.get(:quest_direction_entries, Map.get(direction, :questDirectionEntryId00, 0)),
         zone when is_integer(zone) and zone > 0 <- Map.get(entry, :worldZoneId, 0),
         place when place not in [0, nil] <- Map.get(entry, :worldLocation2Id, 0),
         false <- place in locations,
         {:ok, %{worldId: world}} <- Store.get_world_location(place),
         {:ok, %{worldId: ^world}} <- Store.get_world_location(marker) do
      not event_in_world?(event, world)
    else
      _ -> false
    end
  end

  defp absent_event_place?(_o, _row), do: false

  defp event_in_world?(event, world) do
    case Store.get_public_event(event) do
      {:ok, %{worldId: ^world}} -> true
      _ -> false
    end
  end

  defp place_by_direction?(%{type: @enter_area}), do: true
  defp place_by_direction?(%{type: @activate_entity, data: 0, target_group: 0}), do: true
  defp place_by_direction?(_), do: false

  # The worlds a quest is done in: those of its objectives' map markers and of its receiver's location.
  # CompleteEvent objectives carry them as `quest_worlds` (see `ObjectiveRules.paired_event?/1`).
  defp put_quest_worlds(objectives, entry) do
    if Enum.any?(objectives, &(&1.type == 25)) do
      receivers =
        for k <- [:WorldLocation2IdReceiver, :worldLocation2IdReceiver],
            l = Map.get(entry, k, 0),
            l != 0,
            do: l

      worlds =
        for l <- receivers ++ Enum.flat_map(objectives, & &1.locations),
            {:ok, %{worldId: world}} <- [Store.get_world_location(l)],
            uniq: true,
            do: world

      Enum.map(objectives, fn
        %{type: 25} = o ->
          o |> Map.put(:quest_worlds, worlds) |> Map.put(:quest_level, Map.get(entry, :conLevel))

        o ->
          o
      end)
    else
      objectives
    end
  end

  # A reputation threshold objective ("Raise your Reputation with the Algoroc
  # Accord": ActivateEntity, no data, no TargetGroup, count 1000 or more, flag
  # 0x400) is about the faction the quest rewards reputation with
  # (faction2IdRewardReputation00; 260, 533 and 609 for the three the client
  # data has: counts 1000, 3500 and 1000). `reputation_faction` is that faction.
  @reputation_flag 0x0400
  @reputation_min_count 1000

  defp put_reputation_faction(
         %{type: 5, data: 0, target_group: 0, count: count, flags: flags} = o,
         entry
       )
       when count >= @reputation_min_count and (flags &&& @reputation_flag) != 0 do
    case Map.get(entry, :faction2IdRewardReputation00, 0) do
      0 -> o
      faction -> Map.put(o, :reputation_faction, faction)
    end
  end

  defp put_reputation_faction(o, _entry), do: o

  @doc "A Quest2 column (0 when absent)."
  def field(%__MODULE__{entry: entry}, key), do: Map.get(entry, key, 0)

  @doc """
  Quest-gated items to give on accept: the Item2 ids whose
  `quest2IdActivationRequired` is this quest, whose ItemSpecial casts a spell when
  used, and which no quest pushes or rewards and no CollectItem objective asks for
  (`BezgelorData.Store.quest_activation_items/1`; the rule is a design,
  docs/design/designed-values.md, Quests).
  """
  @spec activation_items(t()) :: [non_neg_integer()]
  def activation_items(%__MODULE__{id: id}), do: BezgelorData.Store.quest_activation_items(id)

  def auto_complete?(info), do: flag?(info, @flag_auto_complete)
  @doc "The quest can be accepted and completed via the communicator."
  def communicator_received?(info), do: flag?(info, @flag_communicator_received)

  @doc """
  Quest2 flag 0x10000: the quest is handed in from the communicator call that closes it. The client's
  call display (FUN_14043bf30, 0x14043c100) shows a call that delivers a quest the player has Accepted
  or Achieved only when the quest has this flag (and the call is one of the quest's own); the call's
  hand-in button then sends ClientQuestComplete with its communicator bit set (FUN_140557000: the bit
  is "a call dialog is open"). 31 quests have the flag, all with a call whose condition is that quest
  Achieved (3673 "Contact with Thayd", call 1281; 5604, call 4501; 6650 "Scientific Method", call
  3168), and only 4 of them also have flag 0x8.
  """
  def call_turn_in?(info), do: flag?(info, @flag_call_turn_in)
  def cannot_abandon?(info), do: flag?(info, @flag_cannot_abandon)
  def cannot_abandon_when_achieved?(info), do: flag?(info, @flag_cannot_abandon_when_achieved)
  def contract?(info), do: flag?(info, @flag_contract)

  @doc """
  Quest2 flag 0x400: the client offers the quest only once a communicator call has offered it. Its
  availability check (FUN_140552550, mask bit 9, reason 0xb) fails such a quest unless the client
  holds it in its map of inactive quests (manager +0x28, FUN_140552fd0: Botched, Mentioned, Abandoned
  or Ignored, filled by FUN_1405fbdc0) or holds it Completed with flag 0x20 or a repeat period. The
  givers' list (0x1405a8d40, mask 0xffffdfff) then shows no marker and no dialog for it.
  """
  def needs_mention?(info), do: flag?(info, @flag_needs_mention)

  @doc "Quest2 flag 0x20: a Completed quest can be taken again (the client's checks above and 0x14043d870)."
  def retakeable?(info), do: flag?(info, @flag_retakeable)

  @doc """
  A Completed quest can be taken again: flag 0x20 or a repeat period. The client's availability
  check (FUN_140552490, mask bit 0, reason 2) refuses a quest it holds in any state, except a
  Completed one with flag 0x20 or a repeat period (Quest2 +0x1b4); such a quest is offered again,
  with no wait for a flag-0x20 quest, which has no period. "Mining Opportunity" (5284, flags 0x21)
  is one: its giver shows it again once it is done.
  """
  @spec take_again?(t()) :: boolean()
  def take_again?(info), do: retakeable?(info) or repeat_period(info) != 0

  defp flag?(info, flag), do: (field(info, :flags) &&& flag) != 0

  @doc "QuestRepeatPeriod: 0 none, 1 daily, 2 weekly, 3 monthly, 4 yearly."
  def repeat_period(info), do: field(info, :questRepeatPeriodEnum)

  @doc """
  Items pushed into the inventory on accept: `[{item_id, count}]`. A count of 0 is 1:
  the four Quest2 rows with a pushed item and count 0 (2648 item 5668, 3510 item 6496,
  3668 item 6912, 5127 item 12882) are tools the quest then needs (3668's Datachron
  Tracking Program has a use spell that its objectives follow), and 113 of the other
  rows say 1 or more, so 0 is "not filled in", not "none". NexusForever's
  `ItemCreate(.., 0)` creates nothing.
  """
  def pushed_items(info) do
    for {id_key, count_key} <- @pushed_item_keys,
        id = field(info, id_key),
        id != 0,
        do: {id, max(field(info, count_key), 1)}
  end

  @doc """
  The item that starts the quest when used, as `[{item_id, 1}]`, or `[]`: Quest2 `preq_item` when
  that item's Item2 `quest2IdActivation` is this quest (true for all 28 quests no creature gives;
  34 other `preq_item`s name an item that does not start the quest).
  """
  @spec starter_items(t()) :: [{non_neg_integer(), pos_integer()}]
  def starter_items(info) do
    case field(info, :preq_item) do
      0 ->
        []

      item ->
        if BezgelorData.Store.item_quest_activation(item) == info.id, do: [{item, 1}], else: []
    end
  end

  @doc """
  Experience rewarded on completion (NexusForever `GetRewardExperience`):
  RewardXpOverride, else Quest2Difficulty.XpMultiplier x
  XpPerLevel[ConLevel].BaseQuestXpPerLevel.
  """
  @spec reward_experience(t()) :: non_neg_integer()
  def reward_experience(info) do
    case field(info, :reward_xpOverride) do
      0 ->
        with {:ok, difficulty} <- Store.get_quest2_difficulty(field(info, :quest2DifficultyId)),
             {:ok, xp} <- Store.get_xp_per_level(field(info, :conLevel)) do
          trunc(f32(f32(difficulty.xpMultiplier) * xp.baseQuestXpPerLevel))
        else
          _ -> 0
        end

      override ->
        override
    end
  end

  @doc """
  Money (credits) rewarded on completion (NexusForever `GetRewardMoney`):
  RewardCashOverride, else ConLevel ^ GameFormula[530].Datafloat0 x
  Quest2Difficulty.CashRewardMultiplier (single precision, as MathF).
  """
  @spec reward_money(t()) :: non_neg_integer()
  def reward_money(info) do
    case field(info, :reward_cashOverride) do
      0 ->
        with {:ok, difficulty} <- Store.get_quest2_difficulty(field(info, :quest2DifficultyId)),
             {:ok, formula} <- Store.get_game_formula(530) do
          base = f32(:math.pow(field(info, :conLevel), f32(formula.datafloat0)))
          trunc(f32(base * f32(difficulty.cashRewardMultiplier)))
        else
          _ -> 0
        end

      override ->
        override
    end
  end

  @doc """
  Reputation rewarded on completion: `[{faction_id, amount}]`.

  NexusForever has none (it skips Quest2Reward type 2). The client tables
  give two sources, both used here (designed; docs/design/designed-values.md):

    * the quest's own columns `faction2IdRewardReputation00/01`, each worth
      `rewardReputationOverride0N` or, with no override, the rule the table's
      other reward columns follow: Quest2Difficulty.repRewardMultiplier x
      XpPerLevel[conLevel].baseRepRewardPerLevel (as XP is
      xpMultiplier x baseQuestXpPerLevel);
    * Quest2Reward rows of type 2 (Reputation): objectId = faction,
      objectAmount = amount. Where a row and a column name the same faction
      the row's explicit amount wins, so nothing is counted twice.
  """
  @spec reward_reputations(t()) :: [{non_neg_integer(), non_neg_integer()}]
  def reward_reputations(info) do
    from_columns =
      for {faction_key, override_key} <- [
            {:faction2IdRewardReputation00, :rewardReputationOverride00},
            {:faction2IdRewardReputation01, :rewardReputationOverride01}
          ],
          faction = field(info, faction_key),
          faction != 0,
          do: {faction, default_reputation(info, field(info, override_key))}

    from_rows =
      for %{quest2RewardTypeId: 2, objectId: faction, objectAmount: amount} <-
            Map.values(info.rewards),
          faction != 0,
          do: {faction, amount}

    rows = Map.new(from_rows)

    (Enum.reject(from_columns, fn {faction, _} -> Map.has_key?(rows, faction) end) ++
       Enum.sort(from_rows))
    |> Enum.reject(fn {_faction, amount} -> amount <= 0 end)
  end

  defp default_reputation(_info, override) when is_number(override) and override > 0,
    do: trunc(override)

  defp default_reputation(info, _override) do
    with {:ok, difficulty} <- Store.get_quest2_difficulty(field(info, :quest2DifficultyId)),
         {:ok, xp} <- Store.get_xp_per_level(field(info, :conLevel)) do
      trunc(
        f32(
          f32(Map.get(difficulty, :repRewardMultiplier, 0)) *
            Map.get(xp, :baseRepRewardPerLevel, 0)
        )
      )
    else
      _ -> 0
    end
  end

  # Objectives (QuestObjectiveInfo / QuestObjective)

  def sequential?(objective), do: (objective.flags &&& @objective_sequential) != 0
  def hidden?(objective), do: (objective.flags &&& @objective_hidden) != 0
  def optional?(objective), do: (objective.flags &&& @objective_optional) != 0

  # QuestObjectiveType SucceedCSI: the visible objective of a unit group whose units a hidden
  # checklist counts.
  @succeed_csi 12
  @group_checklist_types [14, 18]

  @doc """
  Is `objective` the visible face of a hidden checklist on the same units, one that is done with
  the checklist and not with the first unit of it?

  "Survey Says" (5970, GitHub 973): 9039 "Search for survey data on fallen surveyors" (SucceedCSI,
  count 1, no `data`, TargetGroup 2901) and 9038 (a hidden ActivateTargetGroupChecklist, count 5,
  `data` 2901, no text) name the same five Fallen Surveyors. The first one searched completed 9039
  and left the quest log with no objective text for the other four; players stopped at 4 of 5. The
  quest's own text ("None of the dead surveyors have the data?", the Achieved line) is said once all
  five are searched, so 9039 is done when 9038 is (`QuestLog`, the way optional objectives follow).
  This is the only quest of the client data with such a pair (a SucceedCSI by TargetGroup, hidden
  checklist of the same group with a larger count). A designed reading, switch
  `config :bezgelor_world, checklist_followers: false` to give it up (docs/design/designed-values.md,
  Quests).
  """
  @spec checklist_follower?(map(), [map()]) :: boolean()
  def checklist_follower?(%{type: @succeed_csi} = objective, objectives) do
    group = Map.get(objective, :target_group, 0)

    Application.get_env(:bezgelor_world, :checklist_followers, true) == true and
      not hidden?(objective) and Map.get(objective, :data, 0) == 0 and group > 0 and
      Enum.any?(objectives, fn o ->
        o.id != objective.id and hidden?(o) and o.type in @group_checklist_types and
          o.data == group and o.count > objective.count
      end)
  end

  def checklist_follower?(_objective, _objectives), do: false

  @doc """
  Dynamic objectives count progress in per mille rather than units: kill
  objectives with a count above 1 (NexusForever `QuestObjective.IsDynamic`).
  """
  def dynamic?(objective) do
    objective.type in @dynamic_types and objective.count > 1 and
      (objective.flags &&& @objective_unknown_0200) == 0
  end

  @doc """
  An objective with nothing to drive it, which completes with the quest's other
  objectives, like optional ones (and on accept when it is the only one):

    * a hidden objective with no data, no target group and no map marker (e.g.
      QuestObjective 13391 in "Contact with Thayd"). Carbine's server scripts
      completed these;
    * the designed stand-in of audit class `sole_step` (`ObjectiveRules.sole_step_stand_in?/1`:
      "Look to the sky", They're Back! 3766, the quest's only objective). Our design,
      not retail evidence (bez-8fzv).
  """
  def undriven?(objective) do
    (hidden?(objective) and objective.data == 0 and Map.get(objective, :target_group, 0) == 0 and
       Map.get(objective, :locations, []) == []) or
      BezgelorWorld.Quest.ObjectiveRules.sole_step_stand_in?(objective)
  end

  # QuestObjectiveType: CollectItem (data = item), ObtainSchematic (data = a tradeskill
  # schematic: the player must hold what it makes; "Obtain ... for the Logistic Officers").
  @collect_item 4
  @obtain_schematic 38

  @doc """
  The item a CollectItem or ObtainSchematic objective wants the player to hold
  (the schematic's output for the latter), or nil for other objectives.
  """
  @spec collect_item(objective()) :: non_neg_integer() | nil
  def collect_item(%{type: @collect_item, data: item_id}), do: item_id

  def collect_item(%{type: @obtain_schematic, data: schematic_id}) do
    case BezgelorData.Tradeskills.schematic(schematic_id) do
      %{item2IdOutput: item} when item != 0 -> item
      _ -> nil
    end
  end

  def collect_item(_), do: nil

  @doc "The progress at which the objective is complete."
  def max_progress(objective), do: if(dynamic?(objective), do: 1000, else: objective.count)

  # QuestObjectiveType values the client keeps as a checklist (WildStar64.exe 1.7.8.16042,
  # FUN_1405517a0: types 10, 13, 14 ActivateTargetGroupChecklist and 18 TalkToTargetGroup
  # always; 27 and 28 by their data, `@soldier_activate_types`).
  @checklist_types [10, 13, 14, 18]

  # Types 27 and 28 name a PathSoldierActivate row (`data`): FUN_1405517a0 reads the row
  # (FUN_140223380, the "PathSoldierActivate" table) and keeps the objective as a checklist when
  # its soldierActivateModeEnum (+0x10) is 1 or 2. Five objectives are: the cages of "Kidnappings"
  # (4520, objective 6181, row 217: 13677 x 6, captured with indices 0-13), 7191, 7192, 7381, 7647.
  @soldier_activate_types [27, 28]
  @soldier_activate_checklist_modes [1, 2]

  @doc """
  Does the client read this objective's progress as a checklist: a bitmask with one bit
  per unit, the unit's `QuestChecklistIdx` (ServerEntityCreate)? For these objectives the
  client shows the number of set bits as the progress (FUN_1406113b0 calls the objective's
  vtable +0x48, which counts the bits of the value at +0x1c, 0x140575a90) and a unit's own
  bit says whether that unit is done (prerequisite type 94, FUN_14049f5b0 ->
  FUN_140611680: `progress & (1 << idx)` for `idx` < 32). A plain count of 1 sets bit 0:
  every unit with index 0 looks done.

  Types 27 and 28 are checklists when their PathSoldierActivate row's mode is 1 or 2: sent as a
  count, "Kidnappings" (4520) showed 6 cages opened as 0b110, two bits of six (33 %).
  """
  @spec checklist?(objective()) :: boolean()
  def checklist?(%{type: type} = objective) when type in @soldier_activate_types do
    case BezgelorData.Store.get(:path_soldier_activates, Map.get(objective, :data, 0)) do
      {:ok, %{soldierActivateModeEnum: mode}} -> mode in @soldier_activate_checklist_modes
      _ -> false
    end
  end

  def checklist?(objective), do: objective.type in @checklist_types

  @doc false
  def checklist_types, do: @checklist_types

  # Round a float to single precision (C# float arithmetic).
  defp f32(value) do
    <<f::float-32>> = <<value::float-32>>
    f
  end
end
