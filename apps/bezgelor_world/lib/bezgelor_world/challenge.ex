defmodule BezgelorWorld.Challenge do
  @moduledoc """
  One player's challenges: what is unlocked, the active challenge of each
  type, tiers, timers, cooldowns and share offers. Pure: functions take the
  state and the time (system ms) and return `{state, out}`:

    * `{:send, packet}` - to the player
    * `{:save, challenge_id, attrs}` - persist the record (`BezgelorDb.Challenges`)
    * `{:reward, challenge_id, tiers, first_gold?}` - completed with `tiers` (1-3)
    * `{:share, challenge_id}` - offer it to the group
    * `{:log, level, message}`

  NexusForever has no challenges; this is designed from the client
  (docs/research/2026-10-11-events-challenges.md):

    * the messages and their meaning from the client's handlers:
      ServerChallengeUpdate (the state; `*Dt` are ms remaining), ServerChallengeResult
      (Unlock 0, Activate 1, Abandon 3, TimerExpired 4, LeftArea 5,
      AreaRestriction 7, Completed 8 with the tiers 1-based, TierAchieved 9
      with the tier 0-based, TypeAlreadyActive 10, CooldownActive 11,
      LeftAreaWarning 12), ClientChallengeChoice (Activate 1, Abandon 2,
      AcceptShared 14, RejectShared 15);
    * one active challenge per type (the client keeps one slot per type);
    * tiers from ChallengeTier counts (`challengeTierId00-02`); a
      time-tiered challenge (flag 0x08) has its goal in tier 0 and the ms that
      must remain for silver and gold in tiers 1 and 2;
    * what counts, by type: Combat (0) kills of the TargetGroup `target`;
      Ability (1) casts of Spell4 `target`; General (2) a Spell4 or TargetGroup
      target like the others, or with target 0 the touches of its challenge
      NPCs (`touch_creatures/1`: Flitterfly Chaser's flitterflies) when it has
      some, or with a reward pane the uses of the pane's units (Frantic Field
      Medicine's wounded; `pane_counts?/1`; with a target too, Help Wanted's wine glasses), else reaching its indicator location; Item (4) and Collect (5) kills or uses (activations) of the
      units in `targetGroupIdRewardPane` (designed: a drop each). The panes say
      which: of the 75 Collect challenges, 36 panes hold only challenge objects
      (Creature2 creation type 8, such as Pilfering Pearls' Seaspine Mollusk, used
      and never killed) and 18 only creatures ("by killing Slateface Gronyx");
      11 have no pane (their `target` is the collected virtual item, whose source
      the tables do not give): those count the uses of the one challenge object
      named as the item (`collect_creatures/1`, designed), the others are not
      counted; ChecklistActivate (7)
      activations of the TargetGroup `target`;
    * unlocking on entering the challenge's area (`worldZoneIdRestriction`,
      else its zone); starting from the log (Activate), within 30 units of
      `worldLocation2IdStartLocation` when it has one, or on a qualifying
      kill for Combat challenges with flag 0x20;
    * designed times (NexusForever's capture notes: "most commonly 5
      minutes", cooldown "typically 30 minutes", area fail "typically 10
      seconds").
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.{ServerChallengeResult, ServerChallengeUpdate}

  @duration_ms 300_000
  @cooldown_ms 1_800_000
  @area_fail_ms 10_000
  @start_radius 30.0
  @reach_radius 6.0
  @share_timeout_ms 30_000
  @unlimited 0xFFFFFFFF

  @flag_time_tiered 0x08
  @flag_auto_start 0x20

  # GameFormula 1268 dataint0..2: challenge reward points per tier.
  @points_formula 1268
  @default_points 100

  @type_combat 0
  @type_ability 1
  @type_general 2
  @type_item 4
  @type_collect 5
  @type_checklist 7

  # `inside`: the challenges whose start place the player stood in at the last check
  # (`arrived/3` starts a challenge on the way in, not while the player stays). nil until the
  # first check: where the player is then is where the player logged in or entered the zone.
  defstruct records: %{}, active: %{}, shares: %{}, inside: nil

  @type t :: %__MODULE__{}

  @doc "Designed times: `%{duration_ms, cooldown_ms, area_fail_ms}`."
  def times,
    do: %{duration_ms: @duration_ms, cooldown_ms: @cooldown_ms, area_fail_ms: @area_fail_ms}

  # -- table ------------------------------------------------------------------------------

  @doc "A challenge's table data (nil when the client has none)."
  def info(id) do
    key = {__MODULE__, :info, id}

    case :persistent_term.get(key, :none) do
      :none ->
        info = build_info(id)
        if info, do: :persistent_term.put(key, info)
        info

      info ->
        info
    end
  end

  defp build_info(id) do
    case Store.get_challenge(id) do
      {:ok, c} ->
        tiers =
          for t <- [c.challengeTierId00, c.challengeTierId01, c.challengeTierId02], t > 0 do
            case Store.get_challenge_tier(t) do
              {:ok, %{count: n}} -> n
              _ -> 0
            end
          end

        %{
          id: id,
          type: c.challengeTypeEnum,
          target: c.target,
          flags: c.challengeFlags,
          zone_id: c.worldZoneId,
          restriction_zone: c.worldZoneIdRestriction,
          start_location: c.worldLocation2IdStartLocation,
          indicator: c.worldLocation2IdIndicator,
          completion_limit: c.completionCount,
          tiers: tiers,
          reward_track: c.rewardTrackId,
          reward_pane: c.targetGroupIdRewardPane,
          name_text_id: c.localizedTextIdName,
          # A target that is a Spell4 is counted by its cast (`{:cast, t}`); its pane is not then also counted.
          spell_target: c.target > 0 and Store.get(:spells, c.target) != :error,
          time_tiered: (c.challengeFlags &&& @flag_time_tiered) != 0,
          touch:
            if(c.challengeTypeEnum == @type_general and c.target == 0,
              do: touch_creatures(id),
              else: []
            ),
          collect:
            if(c.challengeTypeEnum == @type_collect and c.targetGroupIdRewardPane in [0, nil],
              do: collect_creatures(c.target),
              else: []
            )
        }

      :error ->
        nil
    end
  end

  @doc "Build the creature indexes below now (each reads a client table whole), not in the first zone that asks."
  @spec warm() :: :ok
  def warm do
    collect_creatures(0)
    touch_creatures(0)
    area_index()
    creature_groups(0)
    :ok
  end

  @doc """
  The collectable of a Collect challenge with no reward pane, by the virtual item it collects
  (`target`): the one Creature2 of creation type 8 (a challenge object, used) whose name is the
  virtual item's name, else none. "Grim Cargo" (1047) collects virtual item 970 "Grimvoid Shipping
  Manifest", the name of Creature2 54220 alone (reports 1021, 1466, 1697, 1745); Scrap Yard (80)
  and Roan Skulls (576) likewise. A name shared by several collectables (996 "Eldan Artifact")
  takes none. Designed (the tables give no source for the item): `config :bezgelor_world,
  :challenge_collect_by_name, false` counts none (`counts?/2`).
  """
  @spec collect_creatures(non_neg_integer()) :: [non_neg_integer()]
  def collect_creatures(virtual_item_id) do
    index =
      case :persistent_term.get({__MODULE__, :collect_names}, nil) do
        nil ->
          index = build_collect_index()
          if map_size(index) > 0, do: :persistent_term.put({__MODULE__, :collect_names}, index)
          index

        index ->
          index
      end

    with {:ok, virtual} <- Store.get(:virtual_items, virtual_item_id),
         name when is_binary(name) <- plain_name(Map.get(virtual, :localizedTextIdName)),
         [creature_id] <- Map.get(index, name, []) do
      [creature_id]
    else
      _ -> []
    end
  end

  # Creation type 8 (CollectableUnit) Creature2 ids by plain name.
  defp build_collect_index do
    for c <- Store.list(:creatures_full),
        Map.get(c, :CreationTypeEnum) == 8,
        name = plain_name(Map.get(c, :localizedTextIdName)),
        is_binary(name) and name != "",
        reduce: %{} do
      acc -> Map.update(acc, name, [c[:ID]], &[c[:ID] | &1])
    end
  end

  # A text without its plural markup ("Oxian Oil{p:Oxian Oil}"), as quest objectives match names.
  defp plain_name(text_id) when is_integer(text_id) and text_id > 0 do
    case Store.get(:texts, text_id) do
      {:ok, text} when is_binary(text) ->
        text |> String.replace(~r/\{p:[^}]*\}/, "") |> String.trim()

      _ ->
        nil
    end
  end

  defp plain_name(_text_id), do: nil

  defp collect_by_name?,
    do: Application.get_env(:bezgelor_world, :challenge_collect_by_name, true)

  @doc """
  The challenge NPCs of challenge `id`: the Creature2 rows the designers labelled with it, a
  description that opens with `CH<id>` and says "Challenge NPC" ("CH410 - Everstar Butterfly -
  Everstar Grove - Challenge NPC", the flitterflies of Flitterfly Chaser). A General challenge with
  no target and such NPCs counts their touches (`{:touch, creature_id}`) instead of reaching its
  indicator: Flitterfly Chaser's tier is 6 (ChallengeTier 929) and its achievement, 3505 "Flitter
  Flyin'", asks for six catches. Of the General challenges with no target, only 410 has
  such a label; the other `CH<id>` units are auras, beacons or quest targets (derived from the
  client tables).
  """
  @spec touch_creatures(non_neg_integer()) :: [non_neg_integer()]
  def touch_creatures(id) do
    index =
      case :persistent_term.get({__MODULE__, :touch}, nil) do
        nil ->
          index = build_touch_index()
          if map_size(index) > 0, do: :persistent_term.put({__MODULE__, :touch}, index)
          index

        index ->
          index
      end

    Map.get(index, id, [])
  end

  defp build_touch_index do
    for c <- Store.list(:creatures_full),
        description = Map.get(c, :description) || "",
        String.contains?(String.downcase(description), "challenge npc"),
        [_, ch] <- [Regex.run(~r/\A\s*CH ?(\d+)\b/, description)],
        reduce: %{} do
      acc -> Map.update(acc, String.to_integer(ch), [c[:ID]], &[c[:ID] | &1])
    end
    |> Map.new(fn {k, v} -> {k, Enum.sort(v)} end)
  end

  @doc """
  Is challenge `id` a retired row: no name text and no progress text in the client's text table
  (66 rows, the strings are gone), which no area unlocks. A game master can still unlock one by id.
  `config :bezgelor_world, challenge_skip_retired: false` says none is retired.
  """
  @spec retired?(non_neg_integer()) :: boolean()
  def retired?(id) do
    case Store.get_challenge(id) do
      {:ok, c} -> retired_row?(c)
      _ -> false
    end
  end

  defp retired_row?(c) do
    Application.get_env(:bezgelor_world, :challenge_skip_retired, true) and
      blank?(BezgelorData.Names.text(c.localizedTextIdName)) and
      blank?(BezgelorData.Names.text(c.localizedTextIdProgress))
  end

  defp blank?(text), do: text in [nil, ""]

  @doc "Challenge ids unlocked by being in an area (`worldZoneIdRestriction`, else `worldZoneId`); not a retired row's."
  def area_index do
    case :persistent_term.get({__MODULE__, :areas}, nil) do
      nil ->
        index =
          :challenges
          |> Store.list()
          |> Enum.reject(&retired_row?/1)
          |> Enum.group_by(
            fn c ->
              if c.worldZoneIdRestriction > 0, do: c.worldZoneIdRestriction, else: c.worldZoneId
            end,
            & &1.id
          )

        if map_size(index) > 0, do: :persistent_term.put({__MODULE__, :areas}, index)
        index

      index ->
        index
    end
  end

  @doc """
  The challenge TargetGroups (targets of Combat, ChecklistActivate and
  General challenges, reward panes) a creature belongs to. Challenge groups
  use types the quest index doesn't (9: Creature2 ids as type 1; 11: groups of
  groups), so they get their own reverse index.
  """
  def creature_groups(creature_id) do
    index =
      case :persistent_term.get({__MODULE__, :groups}, nil) do
        nil ->
          index = build_groups()
          if map_size(index) > 0, do: :persistent_term.put({__MODULE__, :groups}, index)
          index

        index ->
          index
      end

    Map.get(index, creature_id, [])
  end

  defp build_groups do
    groups = Map.new(Store.list(:target_groups), &{&1.id, &1})

    wanted =
      :challenges
      |> Store.list()
      |> Enum.flat_map(fn c ->
        target =
          cond do
            c.target == 0 ->
              []

            c.challengeTypeEnum in [@type_combat, @type_checklist] ->
              [c.target]

            c.challengeTypeEnum == @type_general and
                (Store.get(:spells, c.target) == :error or
                   creature_group_target?(c.target, groups)) ->
              [c.target]

            true ->
              []
          end

        target ++ if(c.targetGroupIdRewardPane > 0, do: [c.targetGroupIdRewardPane], else: [])
      end)
      |> Enum.uniq()

    Enum.reduce(wanted, %{}, fn tg, acc ->
      tg
      |> group_members(groups, MapSet.new())
      |> Enum.reduce(acc, fn cid, acc -> Map.update(acc, cid, [tg], &[tg | &1]) end)
    end)
  end

  # A General target that is also a Spell4 id is read as the group when it is a list of creatures
  # (TargetGroup types 1, 9, 11 with a member): the nine challenges that never counted (253, 442,
  # 482, 488, 963, 968, 985, 987, 991) name such units in their progress text, and every Spell4 row
  # of those ids is deprecated, a test or unrelated. A target with no creature group stays a spell
  # (Radish Pull 521, Roan Tipping 138). `challenge_group_targets: false` restores the old reading.
  defp creature_group_target?(id, groups) do
    Application.get_env(:bezgelor_world, :challenge_group_targets, true) and
      group_members(id, groups, MapSet.new()) != []
  end

  defp group_members(id, groups, seen) do
    if MapSet.member?(seen, id) do
      []
    else
      case groups[id] do
        %{type: t} = g when t in [1, 9] ->
          data(g)

        %{type: t} = g when t in [10, 11] ->
          Enum.flat_map(data(g), &group_members(&1, groups, MapSet.put(seen, id)))

        _ ->
          []
      end
    end
  end

  defp data(g), do: for(i <- 0..6, v = Map.get(g, String.to_atom("data#{i}"), 0), v > 0, do: v)

  @doc "The goal count of the tier being worked on (or the last tier's)."
  def goal(%{time_tiered: true, tiers: [g | _]}, _tier), do: max(g, 1)
  def goal(%{tiers: []}, _tier), do: 1
  def goal(%{tiers: tiers}, tier), do: max(Enum.at(tiers, min(tier, length(tiers) - 1)), 1)

  @doc "Tiers achieved with `count` (count-tiered challenges)."
  def tiers_for(%{tiers: tiers}, count), do: Enum.count(tiers, &(count >= max(&1, 1)))

  @doc "Tiers achieved when a time-tiered challenge's goal is reached with `remaining_ms` left."
  def time_tiers(%{tiers: [_goal | times]}, remaining_ms),
    do: 1 + Enum.count(times, &(remaining_ms >= &1))

  def time_tiers(_info, _remaining), do: 1

  @doc "Reward points for completing with `tiers` (GameFormula 1268 dataint0..2, cumulative)."
  def reward_points(tiers) do
    per =
      case Store.get_game_formula(@points_formula) do
        {:ok, f} -> [Map.get(f, :dataint0), Map.get(f, :dataint01), Map.get(f, :dataint02)]
        _ -> []
      end

    per
    |> Enum.concat(List.duplicate(@default_points, 3))
    |> Enum.take(3)
    |> Enum.map(&if(is_integer(&1) and &1 > 0, do: &1, else: @default_points))
    |> Enum.take(tiers)
    |> Enum.sum()
  end

  # -- state ----------------------------------------------------------------------------------

  @doc "From the stored records (`BezgelorDb.Challenges.load/1`)."
  def load(records) do
    %__MODULE__{
      records:
        Map.new(records, fn {id, r} ->
          {id,
           %{
             unlocked: r.unlocked_at != nil,
             completion_count: r.completion_count || 0,
             failure_count: r.failure_count || 0,
             best_tier: r.best_tier || 0,
             last_tier: r.last_tier || 0,
             reward_points: r.reward_points || 0,
             cooldown_until: to_ms(r.cooldown_until)
           }}
        end)
    }
  end

  defp to_ms(nil), do: nil
  defp to_ms(%DateTime{} = dt), do: DateTime.to_unix(dt, :millisecond)

  defp record(s, id),
    do:
      Map.get(s.records, id, %{
        unlocked: false,
        completion_count: 0,
        failure_count: 0,
        best_tier: 0,
        last_tier: 0,
        reward_points: 0,
        cooldown_until: nil
      })

  @doc "Is a challenge active?"
  def active?(%__MODULE__{active: a}, id), do: Map.has_key?(a, id)

  @doc "The active challenge of a type, if any."
  def active_of_type(%__MODULE__{active: a}, type),
    do: Enum.find_value(a, fn {id, r} -> if r.type == type, do: id end)

  # -- client view ------------------------------------------------------------------------------

  @doc "ServerChallengeUpdate with every unlocked (or active) challenge: sent at world entry."
  def login_packet(%__MODULE__{} = s, now) do
    ids = for({id, %{unlocked: true}} <- s.records, do: id) ++ Map.keys(s.active)

    %ServerChallengeUpdate{
      challenges:
        ids
        |> Enum.uniq()
        |> Enum.sort()
        |> Enum.map(&entry(s, &1, now))
        |> Enum.reject(&is_nil/1)
    }
  end

  @doc "One challenge's ServerChallengeUpdate entry."
  def entry(%__MODULE__{} = s, id, now) do
    case info(id) do
      nil ->
        nil

      info ->
        r = record(s, id)
        run = s.active[id]
        cooldown_left = if r.cooldown_until, do: max(r.cooldown_until - now, 0), else: 0
        tier = if run, do: run.tier, else: 0

        %{
          id: id,
          type: info.type,
          target_group_id: info.target,
          current_count: if(run, do: run.count, else: 0),
          goal_count: goal(info, tier),
          objective_completion: objective_completion(info, run),
          current_tier: tier,
          last_reward_tier: r.last_tier,
          completion_count: r.completion_count,
          unlocked: r.unlocked or run != nil,
          activated: run != nil,
          on_cooldown: run == nil and cooldown_left > 0,
          left_area: run != nil and run.area_fail_at != nil,
          time_activated_dt: if(run, do: max(run.deadline - now, 0), else: 0),
          time_total_active: if(run, do: run.duration, else: @duration_ms),
          time_cooldown_dt: if(run, do: 0, else: cooldown_left),
          time_total_cooldown: @cooldown_ms,
          time_area_fail_dt:
            if(run && run.area_fail_at, do: max(run.area_fail_at - now, 0), else: 0),
          time_total_area_fail: @area_fail_ms,
          tier_goals: info.tiers
        }
    end
  end

  # ObjectiveCompletion is what the client draws a multi-kill Combat challenge's progress from:
  # Challenge:GetTotalCount answers 100 for a Combat challenge (no flag 0x40 or 0x100) with a goal
  # above 1, and GetCurrentCount then reads ObjectiveCompletion as a percentage of the final tier
  # goal, never CurrentCount (WildStar64.exe 0x14048f9f0: (OC * 0.01 - G[tier] / G[final]) /
  # (GoalCount / G[final] - G[tier] / G[final]), clamped to 0..1, times 100: the progress within
  # the tier being worked on). We sent 0 and the tracker sat at 0% the whole run (production
  # reports 10 and 15, bez-gdfd). Time-tiered challenges keep sending the count: their tier goals
  # after the first are times, and what the client draws for the few time-tiered Combat ones is
  # unverified.
  defp objective_completion(_info, nil), do: 0
  defp objective_completion(%{time_tiered: true}, run), do: run.count

  defp objective_completion(%{tiers: tiers}, run) do
    final = max(List.last(tiers) || 1, 1)
    min(100, div(run.count * 100, final))
  end

  defp update_packet(s, id, now),
    do: {:send, %ServerChallengeUpdate{challenges: Enum.reject([entry(s, id, now)], &is_nil/1)}}

  # The update after Completed: no longer active, but it keeps the tier it was completed with.
  # The HUD's Complete button reads GetCurrentTier from the client's copy, which this update
  # overwrites; with tier 0 the button showed 0 points and the star went (player report 1126).
  defp completed_update(s, id, now, tiers) do
    challenges =
      for %{} = e <- [entry(s, id, now)], do: %{e | current_tier: tiers}

    {:send, %ServerChallengeUpdate{challenges: challenges}}
  end

  defp result(id, r, data \\ 0),
    do: {:send, %ServerChallengeResult{challenge_id: id, result: r, data: data}}

  # -- unlocking --------------------------------------------------------------------------------

  @doc "The player is in these zones (its WorldZone and parents): unlock the challenges of those areas."
  def zones_entered(%__MODULE__{} = s, zones, now) do
    index = area_index()
    ids = zones |> Enum.flat_map(&Map.get(index, &1, [])) |> Enum.uniq()

    Enum.reduce(ids, {s, []}, fn id, {s, out} ->
      if record(s, id).unlocked do
        {s, out}
      else
        {s, more} = unlock(s, id, now)
        {s, out ++ more}
      end
    end)
  end

  @doc "Unlock a challenge (area, GM): ServerChallengeUpdate, then Result Unlock (\"Unlocked!\")."
  def unlock(%__MODULE__{} = s, id, now) do
    if info(id) == nil or record(s, id).unlocked do
      {s, []}
    else
      s = put_record(s, id, %{unlocked: true})

      {s,
       [
         update_packet(s, id, now),
         result(id, :unlock),
         {:save, id, %{unlocked_at: DateTime.utc_now()}},
         {:log, :info, "unlocked #{id}"}
       ]}
    end
  end

  defp put_record(s, id, changes),
    do: %{s | records: Map.put(s.records, id, Map.merge(record(s, id), changes))}

  # -- starting -------------------------------------------------------------------------------

  @doc """
  ClientChallengeChoice Activate (or a GM): `ctx` = `%{position, zones}`
  (`force: true` skips the start location and area checks). Refusals: cooldown
  (Result 11), outside the start location or area (Result 7), the completion
  limit (GenericFail). Another challenge of the type is abandoned first
  (Result 10).
  """
  def activate(%__MODULE__{} = s, id, now, ctx \\ %{}) do
    info = info(id)
    r = record(s, id)
    force = Map.get(ctx, :force, false)

    cond do
      info == nil ->
        {s, [{:log, :warning, "activate #{id} refused: unknown challenge"}]}

      active?(s, id) ->
        {s, []}

      not r.unlocked and not force and not Map.get(ctx, :shared, false) ->
        {s, [result(id, :generic_fail), {:log, :warning, "activate #{id} refused: not unlocked"}]}

      is_integer(r.cooldown_until) and r.cooldown_until > now and not force ->
        {s, [result(id, :cooldown_active), {:log, :warning, "activate #{id} refused: cooldown"}]}

      info.completion_limit != @unlimited and r.completion_count >= info.completion_limit and
          not force ->
        {s,
         [
           result(id, :generic_fail),
           {:log, :warning, "activate #{id} refused: completed #{r.completion_count} times"}
         ]}

      not force and not Map.get(ctx, :touched, false) and not at_start?(info, ctx) ->
        {s,
         [
           result(id, :area_restriction),
           {:log, :warning, "activate #{id} refused: not at the start location"}
         ]}

      not force and not in_area?(info, Map.get(ctx, :zones)) ->
        {s,
         [
           result(id, :area_restriction),
           {:log, :warning, "activate #{id} refused: outside the area"}
         ]}

      true ->
        {s, out} =
          case active_of_type(s, info.type) do
            nil -> {s, []}
            other -> abandon_out(s, other, now, [result(id, :type_already_active, other)])
          end

        run = %{
          id: id,
          type: info.type,
          count: 0,
          tier: 0,
          started_at: now,
          duration: @duration_ms,
          deadline: now + @duration_ms,
          area_fail_at: nil
        }

        s = %{
          s
          | active: Map.put(s.active, id, run),
            records: Map.put(s.records, id, Map.put(r, :unlocked, true))
        }

        share = if Map.get(ctx, :shared, false), do: [], else: [{:share, id}]

        {s,
         out ++
           [update_packet(s, id, now), result(id, :activate), {:log, :info, "activated #{id}"}] ++
           share}
    end
  end

  defp at_start?(%{start_location: 0}, _ctx), do: true

  defp at_start?(%{start_location: loc}, ctx) do
    case {Map.get(ctx, :position), BezgelorData.get_world_location(loc)} do
      {{_, _, _} = p, {:ok, wl}} ->
        distance(p, {wl.position0, wl.position1, wl.position2}) <=
          max(wl.radius || 0.0, @start_radius)

      {nil, _} ->
        true

      _ ->
        true
    end
  end

  @doc "Is the player inside the challenge's area (`zones`: its WorldZone and parents; nil = unknown)?"
  def in_area?(%{restriction_zone: 0}, _zones), do: true
  def in_area?(_info, nil), do: true
  def in_area?(%{restriction_zone: z}, zones), do: z in zones

  @doc "ClientChallengeChoice Abandon: Result Abandon, no cooldown."
  def abandon(%__MODULE__{} = s, id, now) do
    if active?(s, id), do: abandon_out(s, id, now, []), else: {s, []}
  end

  defp abandon_out(s, id, now, out) do
    s = %{s | active: Map.delete(s.active, id)}

    {s,
     out ++ [result(id, :abandon), update_packet(s, id, now), {:log, :info, "abandoned #{id}"}]}
  end

  # Challenges whose own text forbids taking damage from a fall: "Reach the base of the Canopy
  # Tree without taking damage from falling" (Careful Descent). The client's tables carry no
  # flag for it, and 415 is the only challenge whose text says so (designed, GitHub #1709).
  @no_fall_damage [415]

  @doc """
  The player took damage from a fall: a running challenge that forbids it fails (designed; switch
  `:challenge_fall_damage_fails`, default on).
  """
  def fall_damage(%__MODULE__{} = s, now) do
    if Application.get_env(:bezgelor_world, :challenge_fall_damage_fails, true) do
      Enum.reduce(@no_fall_damage, {s, []}, fn id, {s, out} ->
        if active?(s, id) do
          {s, more} = fail(s, id, :generic_fail, now)
          {s, out ++ more}
        else
          {s, out}
        end
      end)
    else
      {s, []}
    end
  end

  @doc "Leaving the world (logout, teleport): the active challenges end quietly (no cooldown, no failure)."
  def drop_active(%__MODULE__{} = s), do: %{s | active: %{}, shares: %{}}

  # -- progress ---------------------------------------------------------------------------------

  @doc """
  Something happened that may count: `{:kill, creature_id, groups}`,
  `{:cast, spell4_id}`, `{:activate, creature_id, groups}`. Combat challenges
  with flag 0x20 start on a qualifying kill in their area (`ctx`). The running
  challenges in `except` are left alone (a unit that already counted for them).
  """
  def event(%__MODULE__{} = s, what, now, ctx \\ %{}, except \\ []) do
    {s, out} = maybe_auto_start(s, what, now, ctx)

    {s, out, counted} =
      Enum.reduce(Map.values(s.active), {s, out, []}, fn run, {s, out, counted} ->
        info = info(run.id)

        if run.id not in except and counts?(info, what) do
          {s, more} = progress(s, run.id, 1, now)
          {s, out ++ more, [run.id | counted]}
        else
          {s, out, counted}
        end
      end)

    {s, out ++ use_log(s, what, Enum.sort(counted))}
  end

  @doc "The ids of the running challenges that `what` (as for `event/5`) would advance."
  def crediting(%__MODULE__{} = s, what),
    do: for(run <- Map.values(s.active), counts?(info(run.id), what), do: run.id)

  # A used unit that a challenge of the player's takes is logged, counted or not, so that "the
  # clams do nothing" (Pilfering Pearls, 2026-11-30) can be told from "never reached the server":
  # which challenges counted the use, or which unlocked ones would have taken it if started.
  defp use_log(s, {:activate, cid, groups}, counted) do
    waiting =
      for {id, %{unlocked: true}} <- s.records,
          id not in counted,
          not Map.has_key?(s.active, id),
          info = info(id),
          info != nil,
          takes_use?(info, groups),
          do: id

    cond do
      counted != [] ->
        [{:log, :info, "used creature #{cid}: counted for #{inspect(counted)}"}]

      waiting != [] ->
        [
          {:log, :info,
           "used creature #{cid}: not counted, #{inspect(Enum.sort(waiting))} unlocked but not started (start it from the challenge log)"}
        ]

      true ->
        []
    end
  end

  defp use_log(_s, _what, _counted), do: []

  defp takes_use?(%{type: t, reward_pane: tg}, groups)
       when t in [@type_item, @type_collect] and tg > 0,
       do: tg in groups

  defp takes_use?(%{type: @type_checklist, target: tg}, groups), do: tg in groups
  defp takes_use?(%{type: @type_general} = info, groups), do: general_use?(info, groups)
  defp takes_use?(_info, _groups), do: false

  defp counts?(%{type: @type_combat, target: tg}, {:kill, _cid, groups}), do: tg in groups

  defp counts?(%{type: t, reward_pane: tg}, {:kill, _cid, groups})
       when t in [@type_item, @type_collect] and tg > 0, do: tg in groups

  # A challenge object is used, not killed (Pilfering Pearls: the Seaspine Mollusk, bez-8brj).
  defp counts?(%{type: t, reward_pane: tg}, {:activate, _cid, groups})
       when t in [@type_item, @type_collect] and tg > 0, do: tg in groups

  # A pane-less Collect challenge: the use of its collectable (`collect_creatures/1`).
  defp counts?(%{type: @type_collect, collect: [_ | _] = creatures}, {:activate, cid, _groups}),
    do: collect_by_name?() and cid in creatures

  defp counts?(%{type: @type_checklist, target: tg}, {:activate, _cid, groups}), do: tg in groups
  defp counts?(%{type: @type_ability, target: spell}, {:cast, spell}), do: true
  defp counts?(%{type: @type_general, target: t}, {:cast, t}) when t > 0, do: true

  defp counts?(%{type: @type_general, target: 0, touch: [_ | _] = creatures}, {:touch, cid}),
    do: cid in creatures

  defp counts?(%{type: @type_general, target: t}, {:kill, _cid, groups}) when t > 0,
    do: t in groups

  defp counts?(%{type: @type_general} = info, {:activate, _cid, groups}),
    do: general_use?(info, groups)

  defp counts?(_info, _what), do: false

  # A General challenge's use: its target (a TargetGroup or a Spell4 that a unit is in), or the
  # uses of its reward pane's units (`pane_counts?/1`). Frantic Field Medicine 112 has no target
  # and counts its pane (pane 4376, its wounded roan and farmers); Help Wanted 708 has a target
  # (553) that is neither a spell nor a group, so its pane (5268, the wine glasses and bottles)
  # is the only way its uses count.
  defp general_use?(%{target: t, reward_pane: tg} = info, groups),
    do: (t > 0 and t in groups) or (tg > 0 and tg in groups and pane_counts?(info))

  defp maybe_auto_start(s, {:kill, _cid, groups} = what, now, ctx) do
    candidates =
      for {id, %{unlocked: true}} <- s.records,
          info = info(id),
          info != nil,
          info.type == @type_combat,
          (info.flags &&& @flag_auto_start) != 0,
          info.target in groups,
          active_of_type(s, info.type) == nil,
          in_area?(info, Map.get(ctx, :zones)),
          do: id

    case candidates do
      [id | _] ->
        {s, out} = activate(s, id, now, Map.put(ctx, :auto, true))
        # The kill that started it counts too (handled by event/4's loop).
        _ = what
        {s, out}

      [] ->
        {s, []}
    end
  end

  # Touching a challenge NPC starts its unlocked challenge (Flitterfly Chaser: catching a flitterfly
  # starts it, a walkthrough video of the challenge), as a log Activate would; the touch then counts.
  defp maybe_auto_start(s, {:touch, cid}, now, ctx) do
    candidates =
      for {id, %{unlocked: true}} <- s.records,
          not Map.has_key?(s.active, id),
          info = info(id),
          info != nil,
          cid in Map.get(info, :touch, []),
          active_of_type(s, info.type) == nil,
          in_area?(info, Map.get(ctx, :zones)),
          off_cooldown?(s, id, now),
          under_limit?(s, id, info),
          do: id

    case candidates do
      # Anywhere in its area: the challenge NPCs are spread over it, not at its start place.
      [id | _] -> activate(s, id, now, ctx |> Map.put(:auto, true) |> Map.put(:touched, true))
      [] -> {s, []}
    end
  end

  defp maybe_auto_start(s, _what, _now, _ctx), do: {s, []}

  defp off_cooldown?(s, id, now) do
    case record(s, id) do
      %{cooldown_until: until} when is_integer(until) -> until <= now
      _ -> true
    end
  end

  defp under_limit?(s, id, info),
    do:
      info.completion_limit == @unlimited or
        record(s, id).completion_count < info.completion_limit

  @doc """
  Once a second for every player in the zone: an unlocked challenge of the player's zones starts
  when the player walks into its start place: its `worldLocation2IdStartLocation`, else its
  indicator location (`worldLocation2IdIndicator`, the circle its map marker and the log's
  locate arrow point at), within the location's radius (at least #{@start_radius} units). It
  starts on the way in only (the first check after a login or zone entry only records where
  the player stands, so standing inside at login is not a walk in), and only when it could be started from the log without a refusal:
  not active, no other challenge of its type running, off cooldown, under its completion limit.
  Not for a Combat challenge flagged 0x20 (it starts on a qualifying kill) nor for a General
  challenge with no target and no start location (reaching its indicator is its goal).

  Without it no challenge without flag 0x20 ever started by itself: Arachnicide (252) and Egg
  Smasher (253) on Crimson Isle and Pilfering Pearls (328) in Levian Bay sat unlocked in the log
  while the player stood in their areas (player reports 686, 687, 706). Designed
  (docs/design/designed-values.md "Challenges").
  """
  def arrived(%__MODULE__{} = s, now, ctx) do
    position = Map.get(ctx, :position)
    zones = Map.get(ctx, :zones)

    if position == nil or zones == nil do
      {s, []}
    else
      index = area_index()

      inside =
        for zone <- zones,
            id <- Map.get(index, zone, []),
            record(s, id).unlocked,
            info = info(id),
            info != nil,
            loc = start_place(info),
            loc > 0,
            within?(loc, position),
            into: MapSet.new(),
            do: id

      if s.inside == nil do
        # The first check after login or a zone entry: standing in a start place is not
        # walking into it (report 1311).
        {%{s | inside: inside}, []}
      else
        entered = MapSet.difference(inside, s.inside)
        s = %{s | inside: inside}

        Enum.reduce(Enum.sort(entered), {s, []}, fn id, {s, out} ->
          if startable?(s, id, now) do
            {s, more} = activate(s, id, now, Map.put(ctx, :auto, true))
            {s, out ++ more}
          else
            {s, out}
          end
        end)
      end
    end
  end

  # Where a challenge starts by itself (0: it does not).
  defp start_place(%{type: @type_combat, flags: flags}) when (flags &&& @flag_auto_start) != 0,
    do: 0

  defp start_place(%{start_location: loc}) when loc > 0, do: loc
  defp start_place(%{type: @type_general, target: 0}), do: 0
  defp start_place(%{indicator: loc}) when is_integer(loc), do: loc
  defp start_place(_info), do: 0

  defp within?(loc, position) do
    case BezgelorData.get_world_location(loc) do
      {:ok, wl} ->
        distance(position, {wl.position0, wl.position1, wl.position2}) <=
          max(wl.radius || 0.0, @start_radius)

      _ ->
        false
    end
  end

  defp startable?(s, id, now) do
    info = info(id)
    r = record(s, id)

    not active?(s, id) and active_of_type(s, info.type) == nil and
      not (is_integer(r.cooldown_until) and r.cooldown_until > now) and
      (info.completion_limit == @unlimited or r.completion_count < info.completion_limit)
  end

  @doc "Advance an active challenge by `n` (events, GM)."
  def progress(%__MODULE__{} = s, id, n, now) do
    case s.active[id] do
      nil ->
        {s, []}

      run ->
        info = info(id)
        count = run.count + n

        if info.time_tiered do
          if count >= goal(info, 0) do
            complete(s, %{run | count: count}, time_tiers(info, max(run.deadline - now, 0)), now)
          else
            s = %{s | active: Map.put(s.active, id, %{run | count: count})}
            {s, [update_packet(s, id, now)]}
          end
        else
          tier = tiers_for(info, count)
          run = %{run | count: count, tier: tier}
          max_tier = max(length(info.tiers), 1)

          cond do
            tier >= max_tier ->
              complete(s, run, tier, now)

            tier > run_tier(s, id) ->
              s = %{s | active: Map.put(s.active, id, run)}
              {s, [update_packet(s, id, now), result(id, :tier_achieved, tier - 1)]}

            true ->
              s = %{s | active: Map.put(s.active, id, run)}
              {s, [update_packet(s, id, now)]}
          end
        end
    end
  end

  defp run_tier(s, id), do: s.active[id].tier

  defp complete(s, run, tiers, now) do
    id = run.id
    r = record(s, id)

    changes = %{
      completion_count: r.completion_count + 1,
      best_tier: max(r.best_tier, tiers),
      last_tier: tiers,
      reward_points: r.reward_points + reward_points(tiers),
      cooldown_until: now + @cooldown_ms
    }

    # The client builds the "Completed" pop-up when the Completed result arrives, from the state it
    # holds then (ChallengeDisplay:SetChallengeView: the medal and tFinal[GetCurrentTier()] points),
    # and skips updates of a challenge it has marked completed (OnChallengeUpdated). So an update
    # with the run's final count and tier goes first; it said tier 0 and "0 points" while the
    # challenge log got the points (production report 15, bez-gdfd). The update after Completed
    # (the cooldown) keeps the tier too: the Complete button reads GetCurrentTier() from the
    # client's copy when pressed, and a tier-0 update there showed 0 points (#1442).
    final = %{s | active: Map.put(s.active, id, %{run | tier: tiers})}
    s = %{s | active: Map.delete(s.active, id)} |> put_record(id, changes)

    {s,
     [
       update_packet(final, id, now),
       result(id, :completed, tiers),
       completed_update(s, id, now, tiers),
       {:save, id,
        Map.merge(changes, %{
          last_completed_at: DateTime.utc_now(),
          cooldown_until: from_ms(changes.cooldown_until)
        })},
       {:reward, id, tiers, tiers >= 3 and r.best_tier < 3},
       {:log, :info, "completed #{id} with #{tiers} tiers"}
     ]}
  end

  # A failure with no tier reached carries no cooldown when `:challenge_retry_without_tier` is on
  # (designed, player report 1078): the failed-challenge panel's Retry button starts it again.
  defp fail(s, id, reason, now) do
    r = record(s, id)
    reached = if run = s.active[id], do: run.tier, else: 0

    until =
      if reached == 0 and retry_without_tier?(), do: nil, else: now + @cooldown_ms

    changes = %{failure_count: r.failure_count + 1, cooldown_until: until}
    s = %{s | active: Map.delete(s.active, id)} |> put_record(id, changes)

    {s,
     [
       result(id, reason),
       update_packet(s, id, now),
       {:save, id, Map.merge(changes, %{cooldown_until: until && from_ms(until)})},
       {:log, :info, "failed #{id} (#{reason})"}
     ]}
  end

  defp retry_without_tier?,
    do: Application.get_env(:bezgelor_world, :challenge_retry_without_tier, true)

  defp from_ms(ms), do: DateTime.from_unix!(ms, :millisecond)

  # -- the tick ---------------------------------------------------------------------------------

  @doc """
  Once a second: timers (expiry: TimerExpired, completed with the tiers
  reached or failed), the area (leaving: LeftAreaWarning and the area timer;
  its end: LeftArea), reaching a General challenge's indicator, share offers
  that timed out. `ctx` = `%{position, zones}`.
  """
  def tick(%__MODULE__{} = s, now, ctx) do
    {s, out} =
      Enum.reduce(Map.values(s.active), {s, []}, fn run, {s, out} ->
        info = info(run.id)

        cond do
          now >= run.deadline ->
            {s, more} =
              if run.tier >= 1 and not info.time_tiered do
                {s, done} = complete(s, run, run.tier, now)
                {s, [result(run.id, :timer_expired) | done]}
              else
                fail(s, run.id, :timer_expired, now)
              end

            {s, out ++ more}

          run.area_fail_at && now >= run.area_fail_at ->
            {s, more} = fail(s, run.id, :left_area, now)
            {s, out ++ more}

          not in_area?(info, Map.get(ctx, :zones)) and run.area_fail_at == nil ->
            run = %{run | area_fail_at: now + @area_fail_ms}
            s = %{s | active: Map.put(s.active, run.id, run)}
            {s, out ++ [update_packet(s, run.id, now), result(run.id, :left_area_warning)]}

          in_area?(info, Map.get(ctx, :zones)) and run.area_fail_at != nil ->
            run = %{run | area_fail_at: nil}
            s = %{s | active: Map.put(s.active, run.id, run)}
            {s, out ++ [update_packet(s, run.id, now), result(run.id, :left_area_warning)]}

          reached?(info, Map.get(ctx, :position)) ->
            {s, more} = progress(s, run.id, max(goal(info, run.tier) - run.count, 1), now)
            {s, out ++ more}

          true ->
            {s, out}
        end
      end)

    expired =
      for {cid, %{id: id, at: at}} <- s.shares, now - at >= @share_timeout_ms, do: {cid, id}

    Enum.reduce(expired, {s, out}, fn {cid, id}, {s, out} ->
      {%{s | shares: Map.delete(s.shares, cid)},
       out ++
         [{:send, %BezgelorProtocol.Packets.World.ServerChallengeShareTimeout{challenge_id: id}}]}
    end)
  end

  # A General challenge with no target is reaching its indicator location (races, vistas), unless it
  # counts touches of its NPCs or uses of its reward pane's units.
  defp reached?(%{touch: [_ | _]}, _position), do: false

  defp reached?(%{type: @type_general, target: 0, indicator: loc} = info, {_, _, _} = p)
       when loc > 0 do
    if pane_counts?(info), do: false, else: at_indicator?(loc, p)
  end

  defp reached?(_info, _position), do: false

  defp at_indicator?(loc, p) do
    case BezgelorData.get_world_location(loc) do
      {:ok, wl} ->
        distance(p, {wl.position0, wl.position1, wl.position2}) <=
          max(wl.radius || 0.0, @reach_radius)

      _ ->
        false
    end
  end

  # A General challenge counts its reward pane's units (TargetGroup targetGroupIdRewardPane) when
  # its tiers are counts (not a time-tiered challenge's milliseconds) and its first tier has one.
  # With no target that is the rule for 13 challenges, from Frantic Field Medicine (112) to The
  # Price of Clean Energy (1114); Pulp-Gulp Guzzler (666, time-tiered) and the three whose tier is
  # 0 (Grounding the Storm 743, Top of the World 753, Diagnostic Tests 1078) keep the indicator.
  # With a target that is not a cast spell, the pane counts as well (Help Wanted 708, Junk Collector
  # 674, Heart and Souls 742); a target that is a Spell4 is counted by its cast, and its pane is not
  # counted too, so one use is one count (Roan Tipping 138, Road Rage 263). Unless
  # `config :bezgelor_world, :challenge_pane_with_target, false` says the target alone counts.
  defp pane_counts?(
         %{
           type: @type_general,
           reward_pane: tg,
           time_tiered: false,
           tiers: [n | _]
         } = info
       )
       when tg > 0 and n > 0,
       do: info.target == 0 or pane_with_target?(info)

  defp pane_counts?(_info), do: false

  defp pane_with_target?(info),
    do:
      not Map.get(info, :spell_target, false) and
        Application.get_env(:bezgelor_world, :challenge_pane_with_target, true)

  # -- sharing ----------------------------------------------------------------------------------

  @doc "A group member shared `id` (ServerChallengeShared): remembered until accepted, rejected or 30 s pass."
  def offered(%__MODULE__{} = s, id, sharer_guid, now) do
    if active?(s, id) or info(id) == nil do
      {s, []}
    else
      {%{s | shares: Map.put(s.shares, id, %{id: id, sharer: sharer_guid, at: now})},
       [
         {:send,
          %BezgelorProtocol.Packets.World.ServerChallengeShared{
            challenge_id: id,
            sharer_unit_id: sharer_guid
          }}
       ]}
    end
  end

  @doc "AcceptShared: start it (where the sharer is, without the start-location check)."
  def accept_shared(%__MODULE__{} = s, id, now, ctx) do
    case Map.pop(s.shares, id) do
      {nil, _} ->
        {s, []}

      {_offer, shares} ->
        activate(
          %{s | shares: shares},
          id,
          now,
          Map.merge(ctx, %{shared: true, force: false}) |> Map.put(:position, nil)
        )
    end
  end

  @doc "RejectShared."
  def reject_shared(%__MODULE__{} = s, id), do: {%{s | shares: Map.delete(s.shares, id)}, []}

  # -- GM ----------------------------------------------------------------------------------------

  @doc "Clear a cooldown (GM, portal)."
  def clear_cooldown(%__MODULE__{} = s, id, now) do
    s = put_record(s, id, %{cooldown_until: nil})
    {s, [update_packet(s, id, now), {:save, id, %{cooldown_until: nil}}]}
  end

  @doc "A summary for the portal and tests."
  def summary(%__MODULE__{} = s, now) do
    %{
      unlocked: for({id, %{unlocked: true}} <- s.records, do: id) |> Enum.sort(),
      active:
        Map.new(s.active, fn {id, r} ->
          {id,
           %{
             count: r.count,
             tier: r.tier,
             remaining_ms: max(r.deadline - now, 0),
             left_area: r.area_fail_at != nil
           }}
        end),
      records: s.records
    }
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
end
