defmodule BezgelorWorld.Zone.Pets do
  @moduledoc """
  Class pets: the Engineer's bots (Artillerybot, Bruiser Bot) and the Esper's
  Geist, summoned by a SummonPet effect (Spell4Effects type 98,
  `BezgelorWorld.Spell.AuraEffects`). NexusForever has the packet models
  (ServerPetSpawned, ServerPetDespawned, PetEntityModel) and no pet code; the
  rest is designed:

    * **Summon:** the effect's dataBits00 is the pet's Creature2 (Artillerybot
      42683, Geist 32944). It appears 2 m behind its owner as an entity of
      type Pet (24) naming the owner, on the owner's faction and level, and
      the owner gets ServerPetSpawned (the pet frame). A pet with a duration
      (the Geist's 15 s, durationTime) goes when it runs out; one without
      (flag 0x2, the bots) stays until dismissed. Summoning the same spell
      again replaces its pet, except the pets of the same cast: Spectral
      Swarm (55666) has three Proxy rows that each cast its summon (55674),
      and its tooltip manifests three Phantoms ("All 3 Spectral Swarms",
      patch notes 2014-07-01). Each pet has a place, the first one none of
      the owner's other pets holds (of any spell: the Artillerybot and the
      Bruiser Bot are two spells): place 0 is 2 m straight behind the owner,
      the next ones alternately to one side and the other of it (designed:
      1.5 m apart, 2.5 m for the bots). A pet arrives facing its owner's way.
      Engineer bots replace by base ability across ranks and have a limit of two active bots.
    * **AI** (`Zone.CreatureCombat.pet_tick/4`, every creature tick): attack
      the owner's target when it is a living unit the owner's own spells could
      hurt (designed, the owner's rule C4: not an object the player uses),
      with the pet's auto-attack (`pet_attack/1`, else its model's, as
      creatures), with its owner's power (`with_owner_power/2`), turned to
      face its target; the pets of one cast take turns to swing
      (`swing_phase/2`). Otherwise follow the owner, staying within 5 m of
      its place beside the owner's line (two on one point walked one path,
      merged); Go To sends each bot to its place beside the point.
    * **Threat and credit:** the pet's damage counts as its owner's (the
      creature fights the owner, the owner gets the kill), so creature AI
      never has to target a pet.
    * **Bot bars** (retail's, from a contributor's packet logs): while the owner has a bot (a
      lasting, non-passive pet), ServerShowActionBar shows ActionBarShortcutSet 299 in the pet
      bar slot (1): the pet commands 0, 1, 2 and "Go To Location" (41693). The first bot also
      has set 499 in slot 2 and the second in slot 3: one button, that bot's Dismiss. The
      message's unit is the pet (299 names the first bot); a bar is hidden with set 0, unit 0.
      A summon sends the slot 1 and slot 2 bars, ServerPetStanceChanged (Assist) for the new
      bot, the slot 3 bar, then ServerPetSpawned. When the last bot goes: slots 2 and 3 are
      hidden, then ServerPetDespawned, then slot 1; a replaced bot's bars are hidden and shown
      again. Designed: with one of two bots gone only its slot is hidden and slot 1 names the
      other; the next bot takes the free slot; a third has no Dismiss bar.
    * **Orders** (the bots only), from the bars' buttons and `Pet_SetStance`:
        * A pet command button (shortcut type 11: ClientPetCommand; type 12: ClientPetBarCommand)
          sends the bar's slot and the button's index; the command is the button's object in
          the shown set. The client names them (229250, 232141, 232142): 0 "attack your target
          foe": the bots attack the owner's target until it dies, whatever their stance; 1
          "stop their current actions and return to you": the order, the held spot and the
          owner's current target are dropped (they take it again when the owner picks another);
          2 "Bot Command (Despawn)": dismissed; from slot 2 or 3, only that bar's bot.
        * Go To Location (41693, NPCForceAIMovement): they go to its ground point and hold it.
        * ClientPetSetStance, answered with ServerPetStanceChanged (a stance is one bit, see
          `@stances`): Assist (the default) attacks the owner's target; Stay as Assist, from
          the spot where it was given; Passive attacks nothing; Defensive the owner's target
          when it fights the owner, else the nearest creature that does (30 m); Aggressive
          the owner's target, else the nearest hostile creature (15 m). The client names the
          stances; what each does is designed.
    * **Gone:** with its owner's death, when the owner leaves the zone, by the
      Despawn order and by GM action (`dismiss_all/2`). The owner's client is told
      (ServerPetDespawned) and, with the last pet of its cast, loses the summon's
      listed effect (ServerSpellBuffRemove), which it counts the pet active by.
      A bot also goes when its summon leaves the active action set or ability book.

  Pets live in `Zone.Creatures` (spawn definition `:pet`); the owner's player
  info lists them (`:pets`, `%{guid => %{spell4_id, expires_at}}`).
  """

  require Logger

  alias BezgelorCore.Entity
  alias BezgelorData.Store
  alias BezgelorProtocol.{AbilityPackets, Connection, CreatureView, PacketWriter}

  alias BezgelorProtocol.Packets.World.{
    ServerPetDespawned,
    ServerPetSpawned,
    ServerPetStanceChanged,
    ServerSpellBuffRemove
  }

  alias BezgelorWorld.{CreatureViewers, Faction}
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, PlayerAuras}

  @view_range 200.0
  # The ActionBarShortcutSets of the bots' bars (see the moduledoc): the commands in the pet
  # bar slot, and one bot's Dismiss in each of the two slots after it.
  @bot_bar 299
  @bot_slot 1
  @dismiss_bar 499
  @dismiss_slots [2, 3]
  # Pet command shortcut types (ClientPetCommand, ClientPetBarCommand) and the despawn command.
  @command_types [11, 12]
  @despawn 2
  # The stances as the messages carry them: bit n is GameLib.CodeEnumPetStance n. Lua's
  # Pet_SetStance / Pet_GetStance number them as the stock bot UI's stance menu does
  # (ClassResources: 1 Aggro, 2 Defend, 3 Passive, 4 Assist, 5 Stay), so Pet_SetStance(0, 1)
  # sends 16 and a pet spawned with 0 reads back as Assist.
  @assist 1
  @stay 2
  @passive 4
  @defensive 8
  @aggressive 16
  @stances [@aggressive, @assist, @defensive, @passive, @stay]
  @defend_range 30.0
  @aggro_range 15.0
  # Catch-up distance (designed, report 1344): about 13 s of running at 3 m/s slower, inside view range.
  @catch_up_distance 40.0
  @behind 2.0
  # Designed: the pets of one cast stand this far apart, side by side; the bots, which are
  # bigger and may be two of different spells, further.
  @spread 1.5
  @bot_spread 2.5
  @bot_limiter 56_487
  @bot_count_prerequisite 23_199
  @bot_limit 2

  @doc "The aura whose stacks limit active Engineer bots."
  def bot_limiter, do: @bot_limiter

  @doc "How many live pets of this owner count toward the Engineer bot limit?"
  def live_bot_count(state, owner), do: length(live_bot_families(state, owner))

  @doc "One summon family per live Engineer bot, for checking replacements."
  def live_bot_families(state, owner) do
    pets = get_in(state.player_info, [owner, :pets]) || %{}

    for {guid, %{counts_as_bot?: true, spell4_id: spell4_id}} <- pets,
        %{entity: %{health: health}} = creature <- [state.zone_creatures.creatures[guid]],
        is_number(health) and health > 0 and creature[:despawned] != true,
        do: bot_family(spell4_id)
  end

  @doc "For the bot count prerequisite, count only live bots not being replaced."
  def cast_prerequisite_unit(%{live_bot_families: families} = unit, @bot_count_prerequisite, spell4_id) do
    if bot_summon?(spell4_id) do
      put_in(unit.aura_stacks[@bot_limiter], other_bot_count(families, bot_family(spell4_id)))
    else
      unit
    end
  end

  def cast_prerequisite_unit(unit, _prerequisite, _spell4_id), do: unit

  @doc "Whether a summon would exceed the live bot limit after replacing its own family."
  def bot_summon_blocked?(%{live_bot_families: families}, spell4_id)
      when length(families) >= @bot_limit do
    bot_summon?(spell4_id) and bot_limit_reached?(families, bot_family(spell4_id))
  end

  def bot_summon_blocked?(_unit, _spell4_id), do: false

  defp bot_family(spell4_id), do: AbilityPackets.spell4_base(spell4_id) || {:spell4, spell4_id}

  defp other_bot_count(families, replacing_family),
    do: Enum.count(families, &(&1 != replacing_family))

  defp bot_limit_reached?(families, replacing_family),
    do: other_bot_count(families, replacing_family) >= @bot_limit

  defp replaces_pet?(pet, spell4_id, nil, cast_root),
    do: pet.spell4_id == spell4_id and not sibling?(pet, cast_root)

  defp replaces_pet?(pet, spell4_id, family, _cast_root) do
    pet.spell4_id == spell4_id or
      (pet[:counts_as_bot?] == true and bot_family(pet.spell4_id) == family)
  end

  # Each rank of the four Engineer summons proxies the limiter on its owner.
  defp bot_summon?(spell4_id) do
    spell4_id > 0 and
      Enum.any?(Store.get_spell4_effects(spell4_id), fn
        %{effectType: 26, dataBits00: @bot_limiter} -> true
        _ -> false
      end)
  end

  @doc """
  A SummonPet effect from `owner` (`%{effect, spell4_id}`, and `cast_root`, the
  cast it came from, when a spell cast it).
  """
  @spec summon(map(), non_neg_integer(), map()) :: map()
  def summon(state, owner, %{effect: effect, spell4_id: spell4_id} = spec) do
    cast_root = Map.get(spec, :cast_root)

    # Cast admission can precede another spawn. Check the current roster,
    # excluding the bot this spell would replace, before changing it.
    with %{} <- Map.get(state.player_info, owner),
         %Entity{} = entity <- Map.get(state.entities, owner),
         counts_as_bot? = bot_summon?(spell4_id),
         family = if(counts_as_bot?, do: bot_family(spell4_id)),
         false <- counts_as_bot? and bot_limit_reached?(live_bot_families(state, owner), family) do
      now = System.monotonic_time(:millisecond)

      # Keep auras shared with the replacement and sync the limiter after the spawn attempt.
      state =
        dismiss_where(
          state,
          owner,
          fn _guid, pet -> replaces_pet?(pet, spell4_id, family, cast_root) end,
          replacing_with: spell4_id,
          sync_limiter: not counts_as_bot?
        )

      # Read after the dismissal: the pets it left are the ones to keep.
      info = Map.get(state.player_info, owner)
      siblings = Enum.count(Map.get(info, :pets, %{}), fn {_guid, pet} -> pet.spell4_id == spell4_id end)
      creature_id = Map.get(effect, :dataBits00, 0)
      duration = Map.get(effect, :durationTime) || 0
      expires_at = if duration > 0, do: now + duration
      faction = Map.get(info.character, :faction_id) || 166

      # A passive pet (the Scientist's scanbot) only follows. Its place: the first that none
      # of the owner's other pets holds, whatever spell summoned them.
      pet = %{
        owner: owner,
        spell4_id: spell4_id,
        cast_root: cast_root,
        expires_at: expires_at,
        passive: Map.get(effect, :passive, false),
        stance: @assist,
        place: free_place(info),
        counts_as_bot?: counts_as_bot?
      }

      # A marker (False Retreat's, Spell.DesignedLinks.marker?/1) is dropped at its owner's
      # feet and stays there: it holds that spot, attacks nothing and takes no place beside
      # the owner (place -1, which `free_place/1` never hands out).
      marker? = BezgelorWorld.Spell.DesignedLinks.marker?(creature_id)

      {pet, position} =
        if marker?,
          do: {%{pet | passive: true, place: -1} |> Map.put(:spot, entity.position), entity.position},
          else: {pet, behind(entity, pet)}

      # A bot's Dismiss bar: the first slot no other bot holds.
      pet =
        if bot?(pet),
          do: Map.put(pet, :dismiss_slot, Enum.find(@dismiss_slots, &(bar_unit(info, &1) == nil))),
          else: pet

      # It arrives facing its owner's way.
      rotation = {yaw(entity), 0.0, 0.0}

      level = entity.level || 1

      case Creatures.spawn_pet(state.zone_creatures, creature_id, position, level, faction, pet, rotation) do
        {{:ok, guid}, zone_creatures} ->
          # A pet whose model attack is not its own attacks with its pet spell; the pets of
          # one cast take turns to swing (`swing_phase/2`).
          zone_creatures =
            Creatures.update(zone_creatures, guid, fn c ->
              c = Map.put(c, :swing_phase, swing_phase(spell4_id, siblings))

              case pet_attack(spell4_id) do
                nil -> c
                attack -> Map.put(c, :pet_attack, attack)
              end
            end)

          state = %{state | zone_creatures: zone_creatures}
          introduce(state, guid)
          # A bot may take any of the five stances.
          valid = if bot?(pet), do: Enum.sum(@stances), else: 0

          info = Map.update(info, :pets, %{guid => pet}, &Map.put(&1, guid, pet))

          # Retail's order: the bars of slots 1 and 2, the bot's stance, slot 3's bar.
          if bot?(pet) do
            for slot <- [@bot_slot, 2], bar_unit(info, slot), do: show_slot(info, owner, slot)
            send_to(info, %ServerPetStanceChanged{pet_unit_id: guid, stance: @assist})
            if bar_unit(info, 3), do: show_slot(info, owner, 3)
          end

          send_to(info, %ServerPetSpawned{
            pet_unit_id: guid,
            summoning_spell4_id: spell4_id,
            valid_stances: valid,
            stance: @assist
          })

          Logger.info("[Pets] #{owner} summoned pet #{guid} (creature #{creature_id}, spell #{spell4_id})")
          :telemetry.execute([:bezgelor, :pet, :summon], %{count: 1}, %{creature_id: creature_id})

          state = put_in(state.player_info[owner], info)
          if counts_as_bot?, do: sync_bot_limiter(state, owner), else: state

        {{:error, reason}, _} ->
          Logger.warning("[Pets] #{owner}: pet creature #{creature_id} not summoned: #{inspect(reason)}")
          if pet.counts_as_bot?, do: sync_bot_limiter(state, owner), else: state
      end
    else
      _ -> state
    end
  end

  @doc "Forget what the lookups have kept (tests, after reloading static data)."
  @spec reset() :: :ok
  def reset do
    for key <- :persistent_term.get() |> Enum.map(&elem(&1, 0)),
        is_tuple(key) and tuple_size(key) > 1 and elem(key, 0) == __MODULE__,
        do: :persistent_term.erase(key)

    :ok
  end

  @doc """
  The auto-attack of the pet a summoning spell makes, when its creature's model
  attack is not the pet's. No table joins them (designed links, by the spells'
  descriptions); cached.

    * The Engineer's bots have no Creature2ModelInfo (so no model auto-attack),
      but the tables have "Engineer - Pet - <Bot> - ... Auto Attack - Tier 1"
      spells (Artillery Bot 34521: 30 m, 0.5 s cast; Bruiser Bot 35503: 4 m
      melee), matched by the bot's name in the summoning spell's description
      ("Engineer - Pet Summon - Artillery Bot - Summon").
    * Spectral Swarm's Phantoms (Creature2 23207, 52772) share the Geist's model,
      whose attack is Shadow Peep's (4495: Moxie and Assault Power, which a pet
      has none of, so it hit for 0). "Esper - Spectral  Swarm- Summon Pet - Tier
      N" attacks with "Esper - Spectral Swarm - Auto Attack #1 - Tier N" (#2 is
      its second swing, `CreatureCombat`): the Spectral Swarm tooltip of tier N
      names that spell's damage row (tier 2, 55666: "each deal
      $(eff=132866.input0pct) magic damage", 132866 the row of 55682).
  """
  @spec pet_attack(non_neg_integer()) :: non_neg_integer() | nil
  def pet_attack(summon_spell4_id) do
    key = {__MODULE__, :pet_attack, summon_spell4_id}

    case :persistent_term.get(key, :unset) do
      :unset ->
        attack = find_pet_attack(summon_spell4_id)
        :persistent_term.put(key, attack)
        attack

      attack ->
        attack
    end
  end

  defp find_pet_attack(summon_spell4_id) do
    with {:ok, %{description: description}} when is_binary(description) <-
           BezgelorData.Store.get(:spells, summon_spell4_id) do
      cond do
        match = Regex.run(~r/Pet Summon - (.+?) - /, description) ->
          prefix = "Engineer - Pet - #{Enum.at(match, 1)} - "

          find_attack(fn description, _spaced ->
            String.starts_with?(description, prefix) and
              String.ends_with?(description, "Auto Attack - Tier 1")
          end)

        match = Regex.run(~r/^Esper - (.+) - Summon Pet - Tier (\d+)$/, spaced(description)) ->
          [_, name, tier] = match
          wanted = "Esper - #{name} - Auto Attack #1 - Tier #{tier}"
          find_attack(fn _description, spaced -> spaced == wanted end)

        true ->
          nil
      end
    else
      _ -> nil
    end
  end

  @doc """
  When the `index`th pet (from 0) of one cast of `summon_spell4_id` makes its first swing,
  as a fraction of its swing interval (`CreatureCombat.pet_tick/4`): the pets of one cast
  take turns, evenly spread over one swing (index / n), so that they don't all start the
  same attack animation on the same tick for as long as they live. n is how many of these
  pets one cast summons: the most Proxy rows (Spell4Effects type 26) one spell has that cast
  this summon (Spectral Swarm: 3, so 0, 1/3, 2/3); a pet summoned alone (n 1) swings at once.
  Designed: the tables say all three Phantoms of tiers 2 to 9 arrive together (three Proxy
  rows, no delay; tier 1 delays its second by 50 ms) and nothing about when each swings.
  """
  @spec swing_phase(non_neg_integer(), non_neg_integer()) :: float()
  def swing_phase(summon_spell4_id, index) do
    index / max(per_cast(summon_spell4_id), index + 1)
  end

  @proxy 26

  # The most Proxy rows one spell has that cast `summon_spell4_id`, at least 1.
  defp per_cast(summon_spell4_id), do: Map.get(proxy_counts(), summon_spell4_id, 1)

  # Summon spell => the most Proxy rows one spell has that cast it, from the Spell4Effect table
  # (273,000 rows, read once, not once for each summon spell).
  defp proxy_counts do
    cached(:proxy_counts, fn ->
      BezgelorData.Store.list(:spell4_effects)
      |> Enum.reduce(%{}, fn effect, counts ->
        if Map.get(effect, :effectType) == @proxy,
          do:
            Map.update(
              counts,
              {Map.get(effect, :dataBits00), Map.get(effect, :spellId)},
              1,
              &(&1 + 1)
            ),
          else: counts
      end)
      |> Enum.reduce(%{}, fn {{summon, _spell}, n}, by_summon ->
        Map.update(by_summon, summon, n, &max(&1, n))
      end)
    end)
  end

  # The first spell, in the table's order, whose description (and its spaced form) `fun` accepts.
  defp find_attack(fun) do
    Enum.find_value(attack_descriptions(), fn {description, spaced, id} ->
      if fun.(description, spaced), do: id
    end)
  end

  # The descriptions a pet attack can be found by, in the Spell4 table's order, with the Esper's
  # spaced form: the Engineer's bots' ("Engineer - Pet - <Bot> - ... Auto Attack - Tier 1") and the
  # Esper's ("Esper - <Pet> - Auto Attack #1 - Tier N"). The other 66,000 spells are left out, so a
  # summon spell's first cast looks at a few hundred rows, and the table is read once.
  defp attack_descriptions do
    cached(:attack_descriptions, fn ->
      for spell <- BezgelorData.Store.list(:spells),
          {description, spaced} <- [attack_entry(Map.get(spell, :description))],
          do: {description, spaced, spell.id}
    end)
  end

  defp attack_entry(description) when is_binary(description) do
    engineer? = String.starts_with?(description, "Engineer - Pet - ")
    esper? = String.contains?(description, "Esper")
    if engineer? or esper?, do: {description, if(esper?, do: spaced(description))}
  end

  defp attack_entry(_description), do: nil

  @doc """
  Read the tables the summon spells look their pets' attacks up in, now: called once at start
  (`BezgelorWorld.Application`), so that no zone's first cast of a summon spell does it.
  """
  @spec warm() :: :ok
  def warm do
    attack_descriptions()
    proxy_counts()
    :ok
  end

  # Kept in `:persistent_term` (a read copies nothing); an empty answer is the static data not
  # loaded yet, and is not kept.
  defp cached(name, build) do
    key = {__MODULE__, name}

    case :persistent_term.get(key, :unset) do
      :unset ->
        value = build.()
        if value not in [[], %{}], do: :persistent_term.put(key, value)
        value

      value ->
        value
    end
  end

  # A description with its dashes and spaces evened out ("Spectral  Swarm- Summon").
  defp spaced(description),
    do: description |> String.replace(~r/\s*-\s*/, " - ") |> String.replace(~r/\s+/, " ") |> String.trim()

  @doc """
  A pet's unit for its own casts, with its owner's power: the owner's unit
  properties (Assault and Support Power, ratings, damage and healing
  multipliers) over the pet's own. Designed from three pieces of evidence:
  the summoning abilities' tooltips print the pet's damage row with the same
  token as the player's own hits, computed by the client with the player as
  the caster (Spectral Swarm, Geist, the Engineer's bots); the pet rows scale
  with Assault Power and each tier raises only that coefficient (Spectral
  Swarm 0.05316, 0.0579, 0.06264 ... x Assault Power, 2.838 x level in all), so
  with a pet's own (none) a higher tier would add nothing; and retail pets did
  inherit their owner's properties ("Companion: Fixed an issue in which the
  pet would inherit a 0 base healing multiplier", patch notes 2016-08-31). The
  pet stays a non-player caster (the client's GameFormula 712 cap), its
  level is its owner's.
  """
  @spec with_owner_power(map(), map() | nil) :: map()
  def with_owner_power(%{properties: own} = pet_unit, %{properties: owner} = _owner_unit)
      when is_map(owner),
      do: %{pet_unit | properties: Map.merge(own || %{}, owner)}

  def with_owner_power(pet_unit, _owner_unit), do: pet_unit

  @doc "Dismiss the pets `owner` summoned with `spell4_id` (the scanbot: 0)."
  @spec dismiss_spell(map(), non_neg_integer(), non_neg_integer()) :: map()
  def dismiss_spell(state, owner, spell4_id),
    do: dismiss_where(state, owner, fn _guid, pet -> pet.spell4_id == spell4_id end)

  @doc "Dismiss Engineer bots whose summon bases left the owner's active build."
  @spec dismiss_bots(map(), non_neg_integer(), [non_neg_integer()]) :: map()
  def dismiss_bots(state, _owner, []), do: state

  def dismiss_bots(state, owner, removed_bases) do
    dismiss_where(state, owner, fn _guid, pet ->
      pet[:counts_as_bot?] && AbilityPackets.spell4_base(pet.spell4_id) in removed_bases
    end)
  end

  @doc "The guid of `owner`'s pet summoned with `spell4_id`, or nil."
  @spec pet_of(map(), non_neg_integer(), non_neg_integer()) :: non_neg_integer() | nil
  def pet_of(state, owner, spell4_id) do
    pets = get_in(state.player_info, [owner, :pets]) || %{}
    Enum.find_value(pets, fn {guid, pet} -> if pet.spell4_id == spell4_id, do: guid end)
  end

  @doc """
  An order to `owner`'s bots (see the moduledoc): `{:button, slot, index}` (a pet command
  button of a shown bar), `{:command, n}` (to every bot), `{:stance, pet, stance}`
  (ClientPetSetStance, pet 0 for every bot) or `{:go_to, point}`.
  """
  @spec order(map(), non_neg_integer(), tuple(), integer()) :: map()
  def order(state, owner, {:button, slot, index}, now) do
    info = state.player_info[owner]

    with set when is_integer(set) <-
           shown_bar(info, slot) || BezgelorWorld.Zone.PlayerAuras.shown_bar(info, slot),
         {type, command} when type in @command_types <-
           BezgelorData.Store.action_bar_shortcut(set, index) do
      case bar_unit(info, slot) do
        bot when command == @despawn and slot in @dismiss_slots and is_integer(bot) ->
          dismiss_where(state, owner, fn guid, _pet -> guid == bot end)

        _ ->
          order(state, owner, {:command, command}, now)
      end
    else
      _ ->
        Logger.debug("[Pets] #{owner}: no pet command on button #{index} of slot #{slot}")
        state
    end
  end

  def order(state, owner, {:command, @despawn}, _now),
    do: dismiss_where(state, owner, fn _guid, pet -> bot?(pet) end)

  def order(state, owner, {:command, 0}, now) do
    with %{} = info <- state.player_info[owner],
         %{guid: target} <- unit_target(state, info, Map.get(info, :target), now),
         do:
           update_bots(state, owner, fn _guid, pet -> %{pet | attack: target, hold_off: nil} end),
         else: (_ -> state)
  end

  def order(state, owner, {:command, 1}, _now) do
    target = get_in(state.player_info, [owner, :target])

    update_bots(state, owner, fn _guid, pet ->
      %{pet | attack: nil, spot: nil, hold_off: target}
    end)
  end

  def order(state, owner, {:go_to, {_, _, _} = point}, _now) do
    # Each bot holds its own spot beside the point, as it stands beside its owner.
    yaw = yaw(Map.get(state.entities, owner))
    update_bots(state, owner, fn _guid, pet -> %{pet | attack: nil, spot: aside(point, yaw, side(pet))} end)
  end

  def order(state, owner, {:stance, which, stance}, now) when stance in @stances do
    info = state.player_info[owner]

    update_bots(state, owner, fn guid, pet ->
      if which in [0, guid] do
        send_to(info, %ServerPetStanceChanged{pet_unit_id: guid, stance: stance})
        %{pet | stance: stance, spot: if(stance == @stay, do: pet_position(state, guid, now))}
      else
        pet
      end
    end)
  end

  def order(state, owner, order, _now) do
    Logger.debug("[Pets] #{owner}: order #{inspect(order)} not known")
    state
  end

  # Apply `fun` to each of `owner`'s bots (the fields an order uses filled in).
  defp update_bots(state, owner, fun) do
    case Map.get(state.player_info, owner) do
      %{pets: pets} = info when map_size(pets) > 0 ->
        pets =
          Map.new(pets, fn {guid, pet} ->
            pet = Map.merge(%{stance: @assist, attack: nil, spot: nil, hold_off: nil}, pet)
            {guid, if(bot?(pet), do: fun.(guid, pet), else: pet)}
          end)

        put_in(state.player_info[owner], %{info | pets: pets})

      _ ->
        state
    end
  end

  defp pet_position(state, guid, now) do
    case Map.get(state.zone_creatures.creatures, guid) do
      %{} = c -> CreatureCombat.current_position(c, now)
      nil -> nil
    end
  end

  @doc "Dismiss every pet of `owner` (death, leaving, GM)."
  @spec dismiss_all(map(), non_neg_integer()) :: map()
  def dismiss_all(state, owner) do
    state
    |> dismiss_where(owner, fn _guid, _pet -> true end, sync_limiter: false)
    |> sync_bot_limiter(owner)
  end

  defp dismiss_where(state, owner, fun, opts \\ []) do
    case Map.get(state.player_info, owner) do
      %{pets: pets} = info when map_size(pets) > 0 ->
        {gone, kept} = Enum.split_with(pets, fn {guid, pet} -> fun.(guid, pet) end)

        # The bars of a bot that goes are hidden before it does; with the last bot, both
        # Dismiss slots.
        left = %{info | pets: Map.new(kept)}
        gone_bots = for {_, p} <- gone, bot?(p), do: p

        hidden =
          cond do
            gone_bots == [] -> []
            has_bot?(left) -> for %{dismiss_slot: slot} <- gone_bots, slot != nil, do: slot
            true -> @dismiss_slots
          end

        Enum.each(hidden, &show_slot(left, owner, &1))

        state =
          Enum.reduce(gone, state, fn {guid, pet}, state ->
            send_to(info, %ServerPetDespawned{pet_unit_id: guid})

            # The summon's ServerSpellGo listed its SummonPet row on the owner with no end: the
            # client counts the pet active by it (a bot's button stays its Bot Ability) until the
            # cast's entry is removed. The pets of one cast (Spectral Swarm) share it.
            cast = Map.get(pet, :cast_root)

            if is_integer(cast) and
                 not Enum.any?(kept, fn {_, p} -> Map.get(p, :cast_root) == cast end),
               do: send_to(info, %ServerSpellBuffRemove{server_unique_id: cast, targets: [owner]})

            Logger.info("[Pets] #{owner}: pet #{guid} dismissed")

            %{
              state
              | zone_creatures: Creatures.remove(state.zone_creatures, guid),
                creature_casters: Map.delete(state.creature_casters, guid)
            }
          end)

        # Then the bot bar: it names another bot, or goes with the last.
        if bar_unit(info, @bot_slot) != bar_unit(left, @bot_slot),
          do: show_slot(left, owner, @bot_slot)

        info = drop_summon_auras(left, owner, gone, kept, opts[:replacing_with])
        state = put_in(state.player_info[owner], info)

        if Keyword.get(opts, :sync_limiter, true) and Enum.any?(gone, fn {_guid, pet} -> pet[:counts_as_bot?] end),
          do: sync_bot_limiter(state, owner),
          else: state

      _ ->
        state
    end
  end

  # The limiter is a fluff aura, so changing its count only updates the buff.
  # Its first application still comes from the actual Spell4 proxy.
  defp sync_bot_limiter(state, owner) do
    case state.player_info[owner] do
      %{auras: auras} = info when map_size(auras) > 0 ->
        {info, outbound, _changes} =
          PlayerAuras.set_stack_count(info, owner, @bot_limiter, live_bot_count(state, owner))

        for {:to_all, opcode, data} <- outbound,
            {_guid, %{connection: connection}} <- state.player_info do
          Connection.send_packet(connection, opcode, data)
        end

        put_in(state.player_info[owner], info)

      _ ->
        state
    end
  end

  @doc """
  Every pet's tick: expired pets go; the others follow or attack
  (`CreatureCombat.pet_tick/4`). Returns the state and the casts
  (`{pet_guid, request}`) for the zone to run. O(pets).
  """
  @spec tick(map(), integer()) :: {map(), [{non_neg_integer(), map()}]}
  def tick(state, now) do
    Enum.reduce(state.player_info, {state, []}, fn
      {owner, %{pets: pets}}, {state, casts} when map_size(pets) > 0 ->
        state =
          dismiss_where(state, owner, fn _guid, pet -> is_integer(pet.expires_at) and pet.expires_at <= now end)

        pets = get_in(state.player_info, [owner, :pets]) || %{}

        Enum.reduce(Map.keys(pets), {state, casts}, fn guid, {state, casts} ->
          {state, more} = pet_tick(state, owner, guid, now)
          {state, casts ++ more}
        end)

      _, acc ->
        acc
    end)
  end

  defp pet_tick(state, owner, guid, now) do
    with %{} = info <- state.player_info[owner],
         %Entity{position: owner_position} = entity <- state.entities[owner],
         %{} = c <- Map.get(state.zone_creatures.creatures, guid) do
      pet = info.pets[guid]
      {target, pet} = plan(state, info, owner, pet, c, now)
      # It follows its own place beside the owner: two pets on one point would walk one path.
      follow = Map.get(pet, :spot) || aside(owner_position, yaw(entity), side(pet))
      {c, casts} = CreatureCombat.pet_tick(c, follow, target, now, catch_up(owner_position, pet))
      zone_creatures = Creatures.update(state.zone_creatures, guid, fn _ -> c end)
      state = put_in(state.player_info[owner].pets[guid], pet)
      {%{state | zone_creatures: zone_creatures}, casts}
    else
      _ -> {state, []}
    end
  end

  # Catch-up (report 1344, designed): a bot that its owner leaves more than `combat_pet_catch_up_distance`
  # behind, out of combat, is placed beside the owner (CreatureCombat.pet_tick/5). A pet with a held spot
  # (a stay stance, a marker) keeps it: its follow point is the spot, not the owner's side. nil when the
  # switch is off or the pet holds a spot.
  defp catch_up(owner_position, pet) do
    if Map.get(pet, :spot) == nil and Application.get_env(:bezgelor_world, :combat_pet_catch_up, true) do
      {owner_position, Application.get_env(:bezgelor_world, :combat_pet_catch_up_distance, @catch_up_distance)}
    end
  end

  # The owner as the faction rules see it (its faction and reputation).
  defp owner_unit(info) do
    character = Map.get(info, :character) || %{}

    %{
      type: :player,
      faction: Map.get(character, :faction_id) || 166,
      reputation: BezgelorWorld.Progress.ReputationCache.get(Map.get(character, :id))
    }
  end

  defp gathering_node?(%{entity_type: 5, creature_id: id}),
    do: BezgelorWorld.Zone.Harvest.gathering_node(id) != nil

  defp gathering_node?(_unit), do: false

  # What a pet attacks (see the moduledoc), and the pet with an order that is over (its
  # target died) dropped.
  defp plan(_state, _info, _owner, %{passive: true} = pet, _c, _now), do: {nil, pet}

  defp plan(state, info, owner, pet, c, now) do
    case unit_target(state, info, Map.get(pet, :attack), now) do
      %{} = target ->
        {target, pet}

      nil ->
        pet = if Map.get(pet, :attack), do: %{pet | attack: nil}, else: pet
        {stance_target(state, info, owner, pet, c, now), pet}
    end
  end

  defp stance_target(state, info, owner, pet, c, now) do
    held = Map.get(pet, :hold_off)

    owners =
      case Map.get(info, :target) do
        ^held -> nil
        guid -> unit_target(state, info, guid, now)
      end

    case Map.get(pet, :stance, @assist) do
      @passive ->
        nil

      @defensive ->
        if owners && fighting?(state, owners.guid, owner),
          do: owners,
          else: nearest(state, info, pet, c, @defend_range, now, &fighting?(state, &1, owner))

      @aggressive ->
        owners || nearest(state, info, pet, c, @aggro_range, now, fn _ -> true end)

      _assist_or_stay ->
        owners
    end
  end

  # A creature in combat with `owner` on its threat list.
  defp fighting?(state, guid, owner) do
    match?(
      %{ai: %{state: :combat, threat_table: %{^owner => _}}},
      Map.get(state.zone_creatures.creatures, guid)
    )
  end

  # ponytail: a scan of the creatures in range each tick; a pet has few around it.
  defp nearest(state, info, pet, c, range, now, keep?) do
    position = CreatureCombat.current_position(c, now)

    state.zone_creatures
    |> Creatures.in_range(position, range, false, now)
    |> Enum.map(& &1.entity.guid)
    |> Enum.reject(&(&1 == Map.get(pet, :hold_off)))
    |> Enum.filter(keep?)
    |> Enum.map(&unit_target(state, info, &1, now))
    |> Enum.reject(&is_nil/1)
    |> Enum.min_by(&distance(&1.position, position), fn -> nil end)
  end

  # The creature `guid`, when it is a living creature the owner may fight.
  defp unit_target(state, info, guid, now) do
    with guid when is_integer(guid) <- guid,
         %{entity: entity} = c <- Creatures.get(state.zone_creatures, guid, now),
         true <- (entity.health || 0) > 0,
         # Not the whole unit: a pet asks this of the creatures around it four times a second.
         unit = BezgelorWorld.Spell.Unit.target_fields(c),
         # A pet leaves gathering nodes alone (Zone.Harvest), whatever its order or stance.
         false <- gathering_node?(unit),
         true <- owner_may_hurt?(owner_unit(info), unit) do
      %{guid: guid, position: CreatureCombat.current_position(c, now), hit_radius: 1.0}
    else
      _ -> nil
    end
  end

  # A pet attacks only what its owner's own spells could hurt (`Spell.Caster.damageable?/2`: an
  # attackable unit, `Spell.Unit.attackable?/1`, that the faction rules let the owner fight), the
  # owner's rule C4 (designed): not the crates, terminals, mailboxes and other objects the player
  # clicks to use (reports 1510, 1711). Switch: `config :bezgelor_world,
  # pets_attack_only_damageable: false` goes back to the faction rule alone.
  defp owner_may_hurt?(owner, unit) do
    if Application.get_env(:bezgelor_world, :pets_attack_only_damageable, true),
      do: BezgelorWorld.Spell.Caster.damageable?(unit, owner),
      else: Faction.units_hostile?(owner, unit)
  end

  @doc "The owner of `guid` when it is a pet, else nil."
  @spec owner(map(), non_neg_integer()) :: non_neg_integer() | nil
  def owner(state, guid), do: Creatures.pet_owner(state.zone_creatures, guid)

  # The pet appears for every player in view range.
  defp introduce(state, guid) do
    with %{entity: %{position: position}} = creature <- Map.get(state.zone_creatures.creatures, guid) do
      packets = CreatureView.packets_for(creature)

      for {player_guid, %{connection: connection}} <- state.player_info,
          %Entity{position: player_position} <- [state.entities[player_guid]],
          distance(player_position, position) <= @view_range do
        CreatureViewers.add(guid, connection)
        send(connection, {:remember_creature, guid})
        Enum.each(packets, fn {opcode, data} -> Connection.send_packet(connection, opcode, data) end)
      end
    end

    :ok
  end

  # A pet of the cast being summoned (`cast_root`, not nil) is kept.
  defp sibling?(pet, cast_root), do: cast_root != nil and Map.get(pet, :cast_root) == cast_root

  # The first place none of the owner's pets holds (`summon/3`).
  defp free_place(info) do
    taken = MapSet.new(Map.get(info, :pets, %{}), fn {_guid, pet} -> Map.get(pet, :place, 0) end)
    Enum.find(Stream.iterate(0, &(&1 + 1)), &(not MapSet.member?(taken, &1)))
  end

  # A pet stands behind its owner: in place 0 straight behind, in the next places alternately
  # to one side and the other of it (`side/1`).
  defp behind(%Entity{position: {x, y, z}} = entity, pet) do
    yaw = yaw(entity)
    # Forward is (-sin yaw, -cos yaw); behind is the opposite.
    aside({x + :math.sin(yaw) * @behind, y, z + :math.cos(yaw) * @behind}, yaw, side(pet))
  end

  # How far to the side of its owner's line a pet's place is: 0, then +1, -1, +2 ... spreads.
  defp side(pet) do
    place = Map.get(pet, :place, 0)
    spread = if bot?(pet), do: @bot_spread, else: @spread
    div(place + 1, 2) * spread * if(rem(place, 2) == 1, do: 1, else: -1)
  end

  # `side` metres square to the facing `yaw` from `point`: (cos yaw, -sin yaw).
  defp aside({x, y, z}, yaw, side), do: {x + :math.cos(yaw) * side, y, z - :math.sin(yaw) * side}

  defp yaw(%Entity{rotation: {yaw, _, _}}) when is_number(yaw), do: yaw / 1
  defp yaw(_entity), do: 0.0

  # The auras a summon put on its owner through its Proxy rows (the Engineer's bots: "Engineer -
  # Limiter" 56487, a lasting Fluff) go with its pets, unless a pet left was summoned by a spell
  # that proxies the same one, including an incoming replacement. The limiter is synced
  # separately from the live roster. Other removals are told to the owner only.
  defp drop_summon_auras(info, owner, gone, kept, replacing_with) do
    still = Enum.flat_map(kept, fn {_, p} -> summon_proxies(p.spell4_id) end)
    still = MapSet.new(if replacing_with, do: summon_proxies(replacing_with) ++ still, else: still)

    spells =
      gone
      |> Enum.flat_map(fn {_, p} ->
        proxies = summon_proxies(p.spell4_id)
        if p[:counts_as_bot?], do: List.delete(proxies, @bot_limiter), else: proxies
      end)
      |> Enum.reject(&MapSet.member?(still, &1))

    if spells == [] do
      info
    else
      {info, outbound, _changes} =
        BezgelorWorld.Zone.PlayerAuras.remove(info, owner, &(&1.spell4_id in spells), :removed)

      for {_to, opcode, bin} <- outbound, do: Connection.send_packet(info.connection, opcode, bin)
      info
    end
  end

  defp summon_proxies(spell4_id) do
    for e <- BezgelorData.Store.get_spell4_effects(spell4_id),
        Map.get(e, :effectType) == @proxy,
        id = Map.get(e, :dataBits00, 0),
        id > 0,
        uniq: true,
        do: id
  end

  @doc "The ActionBarShortcutSet the bots show in ShortcutSet slot `slot`, or nil."
  @spec shown_bar(map() | nil, non_neg_integer()) :: non_neg_integer() | nil
  def shown_bar(info, slot) do
    if bar_unit(info, slot), do: if(slot == @bot_slot, do: @bot_bar, else: @dismiss_bar)
  end

  @doc """
  The bot the bar in ShortcutSet slot `slot` names, or nil: the bot bar's is the bot with the
  first Dismiss slot, a Dismiss bar's the bot that holds the slot.
  """
  @spec bar_unit(map() | nil, non_neg_integer()) :: non_neg_integer() | nil
  def bar_unit(info, slot) do
    pets = Map.get(info || %{}, :pets, %{})
    bots = for {guid, pet} <- pets, bot?(pet), do: {Map.get(pet, :dismiss_slot), guid}

    case slot do
      @bot_slot ->
        # nil (no Dismiss slot) sorts after the numbers.
        bots |> Enum.min(fn -> {nil, nil} end) |> elem(1)

      slot when slot in @dismiss_slots ->
        Enum.find_value(bots, fn {held, guid} -> if held == slot, do: guid end)

      _ ->
        nil
    end
  end

  defp bot?(pet), do: is_nil(pet.expires_at) and not pet.passive

  defp has_bot?(info), do: Enum.any?(Map.get(info || %{}, :pets, %{}), fn {_, p} -> bot?(p) end)

  # Send the owner what slot `slot` shows now: the bots' bar, else an ActionBarSet aura's, else
  # nothing.
  defp show_slot(%{connection: connection} = info, owner, slot) do
    {unit, set} =
      case bar_unit(info, slot) do
        nil -> {owner, BezgelorWorld.Zone.PlayerAuras.shown_bar(info, slot) || 0}
        bot -> {bot, shown_bar(info, slot)}
      end

    {:to_player, opcode, bin} = BezgelorWorld.Zone.PlayerAuras.action_bar(unit, slot, set)
    Connection.send_packet(connection, opcode, bin)
  end

  defp send_to(%{connection: connection}, %module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    Connection.send_packet(connection, module.opcode(), PacketWriter.to_binary(writer))
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
end
