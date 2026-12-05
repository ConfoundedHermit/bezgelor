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
      patch notes 2014-07-01). Those stand side by side behind the owner.
      A pet arrives facing its owner's way. Engineer bots replace by base
      ability across ranks and have a limit of two active bots.
    * **AI** (`Zone.CreatureCombat.pet_tick/4`, every creature tick): attack
      the owner's target when it is a living creature hostile to the owner,
      with the pet's auto-attack (`pet_attack/1`, else its model's, as
      creatures), with its owner's power (`with_owner_power/2`), turned to
      face its target; the pets of one cast take turns to swing
      (`swing_phase/2`). Otherwise follow the owner, staying within 5 m.
    * **Threat and credit:** the pet's damage counts as its owner's (the
      creature fights the owner, the owner gets the kill), so creature AI
      never has to target a pet.
    * **Gone:** with its owner's death, when the owner leaves the zone, and
      by GM action (`dismiss_all/2`). A bot also goes when its summon is
      removed from the active action set or lost from the ability book.

  Pets live in `Zone.Creatures` (spawn definition `:pet`); the owner's player
  info lists them (`:pets`, `%{guid => %{spell4_id, expires_at}}`).
  """

  require Logger

  alias BezgelorCore.Entity
  alias BezgelorData.Store
  alias BezgelorProtocol.{AbilityPackets, Connection, CreatureView, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ServerPetDespawned, ServerPetSpawned}
  alias BezgelorWorld.{CreatureViewers, Faction}
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, PlayerAuras}

  @view_range 200.0
  @behind 2.0
  # Designed: the pets of one cast stand this far apart, side by side.
  @spread 1.5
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

  defp bot_family(spell4_id), do: AbilityPackets.spell4_base(spell4_id) || {:spell4, spell4_id}

  defp other_bot_count(families, replacing_family), do: Enum.count(families, &(&1 != replacing_family))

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
         true <- not counts_as_bot? or other_bot_count(live_bot_families(state, owner), family) < @bot_limit do
      now = System.monotonic_time(:millisecond)

      state =
        dismiss_where(
          state,
          owner,
          fn _guid, pet -> replaces_pet?(pet, spell4_id, family, cast_root) end,
          not counts_as_bot?
        )

      # Read after the dismissal: the pets it left are the ones to keep.
      info = Map.get(state.player_info, owner)
      siblings = Enum.count(Map.get(info, :pets, %{}), fn {_guid, pet} -> pet.spell4_id == spell4_id end)
      creature_id = Map.get(effect, :dataBits00, 0)
      duration = Map.get(effect, :durationTime) || 0
      expires_at = if duration > 0, do: now + duration
      faction = Map.get(info.character, :faction_id) || 166
      position = behind(entity, siblings)

      # A passive pet (the Scientist's scanbot) only follows.
      pet = %{
        owner: owner,
        spell4_id: spell4_id,
        cast_root: cast_root,
        expires_at: expires_at,
        passive: Map.get(effect, :passive, false),
        counts_as_bot?: counts_as_bot?
      }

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
          send_to(info, %ServerPetSpawned{pet_unit_id: guid, summoning_spell4_id: spell4_id})
          Logger.info("[Pets] #{owner} summoned pet #{guid} (creature #{creature_id}, spell #{spell4_id})")
          :telemetry.execute([:bezgelor, :pet, :summon], %{count: 1}, %{creature_id: creature_id})

          state =
            update_in(state.player_info[owner], fn owner_info ->
              Map.update(owner_info, :pets, %{guid => pet}, &Map.put(&1, guid, pet))
            end)

          if pet.counts_as_bot?, do: sync_bot_limiter(state, owner), else: state

        {{:error, reason}, _} ->
          Logger.warning("[Pets] #{owner}: pet creature #{creature_id} not summoned: #{inspect(reason)}")
          if pet.counts_as_bot?, do: sync_bot_limiter(state, owner), else: state
      end
    else
      _ -> state
    end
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
          find_spell(&(String.starts_with?(&1, prefix) and String.ends_with?(&1, "Auto Attack - Tier 1")))

        match = Regex.run(~r/^Esper - (.+) - Summon Pet - Tier (\d+)$/, spaced(description)) ->
          [_, name, tier] = match
          wanted = "Esper - #{name} - Auto Attack #1 - Tier #{tier}"
          find_spell(&(spaced(&1) == wanted))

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

  # The most Proxy rows one spell has that cast `summon_spell4_id`, at least 1; cached.
  defp per_cast(summon_spell4_id) do
    key = {__MODULE__, :per_cast, summon_spell4_id}

    case :persistent_term.get(key, :unset) do
      :unset ->
        n =
          BezgelorData.Store.list(:spell4_effects)
          |> Enum.filter(
            &(Map.get(&1, :effectType) == @proxy and Map.get(&1, :dataBits00) == summon_spell4_id)
          )
          |> Enum.frequencies_by(&Map.get(&1, :spellId))
          |> Map.values()
          |> Enum.max(fn -> 1 end)

        :persistent_term.put(key, n)
        n

      n ->
        n
    end
  end

  defp find_spell(fun) do
    Enum.find_value(BezgelorData.Store.list(:spells), fn spell ->
      if fun.(Map.get(spell, :description) || ""), do: spell.id
    end)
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

  @doc "Dismiss every pet of `owner` (death, leaving, GM)."
  @spec dismiss_all(map(), non_neg_integer()) :: map()
  def dismiss_all(state, owner) do
    state
    |> dismiss_where(owner, fn _guid, _pet -> true end, false)
    |> sync_bot_limiter(owner)
  end

  defp dismiss_where(state, owner, fun, sync_limiter? \\ true) do
    case Map.get(state.player_info, owner) do
      %{pets: pets} = info when map_size(pets) > 0 ->
        {gone, kept} = Enum.split_with(pets, fn {guid, pet} -> fun.(guid, pet) end)

        state =
          Enum.reduce(gone, state, fn {guid, _pet}, state ->
            send_to(info, %ServerPetDespawned{pet_unit_id: guid})
            Logger.info("[Pets] #{owner}: pet #{guid} dismissed")

            %{
              state
              | zone_creatures: Creatures.remove(state.zone_creatures, guid),
                creature_casters: Map.delete(state.creature_casters, guid)
            }
          end)

        state = put_in(state.player_info[owner], %{info | pets: Map.new(kept)})

        if sync_limiter? and Enum.any?(gone, fn {_guid, pet} -> pet[:counts_as_bot?] end),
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
         %Entity{position: owner_position} <- state.entities[owner],
         %{} = c <- Map.get(state.zone_creatures.creatures, guid) do
      target = if get_in(info, [:pets, guid, :passive]), do: nil, else: target(state, info, now)
      {c, casts} = CreatureCombat.pet_tick(c, owner_position, target, now)
      zone_creatures = %{state.zone_creatures | creatures: Map.put(state.zone_creatures.creatures, guid, c)}
      {%{state | zone_creatures: zone_creatures}, casts}
    else
      _ -> {state, []}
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

  # The owner's target, when it is a living creature the owner may fight.
  defp target(state, info, now) do
    with guid when is_integer(guid) <- Map.get(info, :target),
         %{entity: entity} = c <- Creatures.get(state.zone_creatures, guid, now),
         true <- (entity.health || 0) > 0,
         true <- Faction.units_hostile?(owner_unit(info), BezgelorWorld.Spell.Unit.from_creature(c)) do
      %{guid: guid, position: CreatureCombat.current_position(c, now), hit_radius: 1.0}
    else
      _ -> nil
    end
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

  # The `index`th pet of a cast: the first straight behind the owner, the next ones
  # alternately to one side and the other of it, @spread apart.
  defp behind(%Entity{position: {x, y, z}} = entity, index) do
    yaw = yaw(entity)
    side = div(index + 1, 2) * @spread * if(rem(index, 2) == 1, do: 1, else: -1)

    # Forward is (-sin yaw, -cos yaw); behind is the opposite, and (cos yaw, -sin yaw)
    # is square to both.
    {x + :math.sin(yaw) * @behind + :math.cos(yaw) * side, y,
     z + :math.cos(yaw) * @behind - :math.sin(yaw) * side}
  end

  defp yaw(%Entity{rotation: {yaw, _, _}}) when is_number(yaw), do: yaw / 1
  defp yaw(_entity), do: 0.0

  defp send_to(%{connection: connection}, %module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    Connection.send_packet(connection, module.opcode(), PacketWriter.to_binary(writer))
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
end
