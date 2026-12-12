defmodule BezgelorWorld.Quest.ZoneAbilities do
  @moduledoc """
  Quest abilities a zone calls for: objectives done with a spell that no client table gives the
  player, linked by `tools/quest_zone_abilities.py` (its docstring has the rule) into
  `apps/bezgelor_data/priv/data/quest_zone_abilities.json`. One across all quests: "Call a
  Greenbough Guardian in Point Firestorm to destroy Firestorm Flingatron catapults" (Greenbough
  Guardian 6672, QuestObjective 10392) with Spell4 34493 "Call of the Guardian", whose cast
  prerequisite is InSubZone Point Firestorm and whose only effect is a RavelSignal.

  `BezgelorWorld.Quest.Abilities` puts the spell on the quest tracker for the objective while it
  is unfinished. A cast is for the nearest of the objective's units within `radius/1` of the
  player that they have not used up (`BezgelorWorld.Zone.Instance`): a press with none in reach is
  refused before the cast bar runs, and a cast that goes off uses that unit, or hands it to the
  spell's script (`BezgelorWorld.Scripts.CallOfTheGuardian`: the guardian smashes it, and the use
  counts when the smash lands). Designed, docs/design/designed-values.md, "Quest abilities".

  A spell whose cast group is the objective's own TargetGroup is linked too: "Round up some
  Rowsdowers" (Rowsdower at Stake 7000, QuestObjective 12751) with Spell4 36312 "Rowsdower
  Roundup", the only way an Exile can do that step (the one Rowsdower the client lets be used is
  Dominion-only). Its own Activate effect uses the Rowsdower it is cast at, so that unit is the
  cast's (`Zone.Instance.spell_cast_hooks/4`).

  Links no rule of the tool finds are designed here (`@designed`) and added to the file's: "Feed
  Famished Farmers at the Bingberry Distillery" (Vital Harvest 6215, QuestObjective 9447) with
  Spell4 32541 "bingberry toss", and the two Shade's Eve effigy quests with Spell4 72901 "Throw Torch".
  """

  require Logger

  @file_name "quest_zone_abilities.json"
  # A link whose objective unit wears no ring (none so far): the reach the first version used.
  @default_radius 25.0

  # Links no client-table rule finds, our choice (docs/design/designed-values.md, "Quest abilities"):
  # objective id => {spell4 id, reach in metres}. A file link for the same objective wins.
  #
  # "Feed Famished Farmers at the Bingberry Distillery" (Vital Harvest 6215, 9447: ActivateEntity,
  # data 0, TargetGroup 3279 = Famished Farmer 27490, 27491) names units with nothing to press.
  # Spell4 32541 "Q6215 - bingberry toss" (a player tooltip, granted by no table, effects a
  # RavelSignal and type 107, so the tool's zone rule does not take it) has the two farmers as its
  # cast group (TargetGroup 3059); the tool's cast-group rule takes SucceedCSI objectives only.
  # Reach: the spell's targetMaxRange, 5 m.
  #
  # "Use the Fire Extinguisher to extinguish fires on burning citizens and burning buildings" (Fire Brigade
  # 4757, 6619: TargetGroup 2074, citizens 20404 and 20405 with nothing to press; report 1985). Spell4 26731
  # "Q4757 - Extinguishing Fire" is granted by no table. Reach 10 m: ours (the spell's own range is 35 m).
  #
  # "Scan personnel inside the Gold Legion Listening Post" (Outing the Mole 7658, 13944: ActivateEntity,
  # data 37723, the Fort Communications Specialist, no activate spell) had nothing to scan with (report
  # 1979). Spell4 40662 "Q7658 - Reading Vitals - Quest Spell" is granted by no table, and its rows apply
  # to creature 37723 only. Reach: its targetMaxRange, 10 m. The scan does not use its unit up (`@aimed`):
  # the quest's hidden step 13958 kills the same creature (`Quest.Foes` turns it hostile to the holder),
  # so a scanned specialist must stay in view.
  #
  # "An All-Consuming Passion" (Exile 8806, Dominion 8818, Whitevale; GitHub #969): "Play the holorecording to lure
  # the Dazed Mutation back to Varill Goldwood / Fezar" (SucceedCSI 15812 / 15825, `data` the Dazed Mutation 56731 /
  # 46429, neither with an activate spell). Spell4 45251 / 45342 "Play Message - Whitevale T3 - Q8806 / Q8818" (name
  # "Play Recording", Spell4Base 29316 / 29388, zone Whitevale, one RavelSignal effect) is tagged with the quest and
  # granted by no table. The cast counts for the Dazed Mutation within reach and sends it off (`spends_unit?/1`: it
  # leaves the player's view, as if it had gone to its mate). Reach: 25 m, ours (the spell has no range of its own).
  # Switch `config :bezgelor_world, lure_recording: false`, which takes both links (and the step after) away.
  #
  # "Use Gambler's Glue to slow Ric Longchanks" (You Can Run... 5257, 7722) has no unit activation.
  # Its spell (29062) is granted by no table. Both the objective and the spell's cast group name
  # only Ric (21646). Reach is the spell's targetMaxRange. The cast does not use Ric up.
  @designed %{
    9_447 => {32_541, 5.0},
    15_812 => {45_251, 25.0},
    15_825 => {45_342, 25.0},
    6_619 => {26_731, 10.0},
    7_722 => {29_062, 32.0},
    13_944 => {40_662, 10.0},
    18_322 => {72_901, 20.0},
    18_324 => {72_901, 20.0}
  }
  @aimed [40_662, 29_062]

  # The Shade's Eve effigy quests (9588 Exile, 9589 Dominion: 18322, 18324) are ActivateEntity with
  # `data` Spell4 72901 "Q9588/9589 Throw Torch" on the Sinister Effigy 63228 (TargetGroup 10889), 15 of
  # them; no table grants the spell (reports 293, 1299, 1920, 1964, 1969). Reach: its targetMaxRange, 20 m.

  # `{quest id, objective index}` of the linked steps whose spell also advances them itself (72901 casts
  # Spell4 76765/76771, a QuestAdvanceObjective row each): the unit the cast was for counts, once.
  @counted_by_unit [{9588, 0}, {9589, 0}]

  @doc "Is a spell's own QuestAdvanceObjective for step `index` of `quest_id` left to the unit's count?"
  @spec counted_by_unit?(non_neg_integer(), non_neg_integer()) :: boolean()
  def counted_by_unit?(quest_id, index), do: {quest_id, index} in @counted_by_unit

  @doc "`%{objective_id => spell4_id}` for every linked objective."
  @spec all() :: %{non_neg_integer() => non_neg_integer()}
  def all, do: data().links

  @doc """
  How near (metres) one of its objective's units a cast of Spell4 `spell4_id` must be: the ring
  the unit wears while the objective is open (`radius` in the file, derived by the tool: 9.95 m
  for the Flingatrons), else #{@default_radius}.
  """
  @spec radius(non_neg_integer()) :: float()
  def radius(spell4_id), do: Map.get(data().radii, spell4_id, @default_radius)

  defp data do
    case :persistent_term.get({__MODULE__, :data}, nil) do
      nil ->
        data = load()
        :persistent_term.put({__MODULE__, :data}, data)
        data

      data ->
        data
    end
  end

  @doc "The ability of QuestObjective `objective_id`, or nil."
  @spec spell_for(non_neg_integer()) :: non_neg_integer() | nil
  def spell_for(objective_id), do: Map.get(all(), objective_id)

  @doc "The objectives Spell4 `spell4_id` is the ability of."
  @spec objectives_of(non_neg_integer()) :: [non_neg_integer()]
  def objectives_of(spell4_id), do: for({o, ^spell4_id} <- all(), do: o)

  @doc """
  Does a cast of Spell4 `spell4_id` use its unit up (the zone then takes the unit out of the
  player's view once nothing else wants it)? True unless the link only aims at the unit: a ball
  kicked at a unit ("Kick Ball at Stormseeker Totem", Hearts To Grow 6594, Spell4 34698) only aims
  at it, and the Elder Brood-Mother it is kicked at last is the one the quest is handed in to.
  """
  @spec spends_unit?(non_neg_integer()) :: boolean()
  def spends_unit?(spell4_id), do: not MapSet.member?(data().aimed, spell4_id)

  @doc false
  def parse(%{"abilities" => abilities}) do
    %{
      links: Map.new(abilities, fn a -> {a["objective_id"], a["spell4_id"]} end),
      radii: for(%{"radius" => r} = a when is_number(r) <- abilities, into: %{}, do: {a["spell4_id"], r / 1}),
      aimed: for(%{"spends_unit" => false} = a <- abilities, into: MapSet.new(), do: a["spell4_id"])
    }
  end

  def parse(_), do: %{links: %{}, radii: %{}, aimed: MapSet.new()}

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    parsed =
      with {:ok, body} <- File.read(path),
           {:ok, json} <- Jason.decode(body) do
        parse(json)
      else
        error ->
          Logger.warning("[Quest] No zone abilities (#{path}): #{inspect(error)}")
          parse(nil)
      end

    with_designed(parsed)
  end

  @doc false
  def with_designed(%{links: links, radii: radii, aimed: aimed} = data) do
    # `config :bezgelor_world, <key>, false` takes that designed link out (the links are read once, at load).
    # A link that is not recorded retail behaviour ships off: `mole_reading` is in only when set to `true`.
    off =
      for {key, ids, default} <- [{:fire_extinguisher, [6_619], true}, {:mole_reading, [13_944], false}],
          Application.get_env(:bezgelor_world, key, default) != true,
          id <- ids,
          do: id

    # `config :bezgelor_world, lure_recording: false` takes the Play Recording links of An All-Consuming Passion out.
    off =
      if Application.get_env(:bezgelor_world, :lure_recording, true) == false,
        do: off ++ [15_812, 15_825],
        else: off

    # `config :bezgelor_world, :effigy_torch, true` turns on the Shade's Eve torch (18322, 18324). Off by
    # default: a designed ability the client has not been seen to use (docs/design/designed-values.md).
    off =
      if Application.get_env(:bezgelor_world, :effigy_torch, false) == true,
        do: off,
        else: off ++ [18_322, 18_324]

    designed = Map.drop(@designed, Map.keys(links) ++ off)

    %{
      data
      | links: Map.merge(links, Map.new(designed, fn {o, {spell, _}} -> {o, spell} end)),
        radii: Map.merge(Map.new(designed, fn {_, {spell, r}} -> {spell, r} end), radii),
        aimed: MapSet.union(aimed, MapSet.new(@aimed))
    }
  end
end
