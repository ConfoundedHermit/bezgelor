defmodule BezgelorWorld.Zone.SpeedPads do
  @moduledoc """
  Hoverboard speed pads and holorings: the pad's boost, cast on a rider who
  crosses it.

  The pads are ordinary captured creatures (Creature2 73461 "Extra Booster -
  NPEU - Part 1 - Coralus" x31 in the New Player Experience, 71695 / 72038 /
  72039 in Deradune, 75868 on the Lifty course, the holoring 73416 x22 in the
  NPE, ...). None of them has an activate spell, and the client has no
  touch/collide message: retail detected the crossing on the server, as it did
  for the Eldan Teleporters (`docs/research/2026-10-14-exo-lab-teleporters.md`).
  The pad -> boost pairing is designed data
  (`apps/bezgelor_data/priv/data/speed_pads.json`, provenance `derived`; each
  record's basis is the shared tag in the pad's and the spell's names) and is
  described in docs/design/designed-values.md, "Speed pads".

  ## The rule

  A mounted player's movement update moves it from A to B; a pad fires when
  the segment A-B passes within the pad's radius of the pad's trigger centre,
  so a boosted board that crosses a 2 m pad in about 0.1 s still hits it
  (`crossed/3`). The trigger is a sphere. By default it is centred on the
  spawn point and its radius is the pad creature's model hit radius times its
  model scale (Creature2ModelInfo.hitRadius x Creature2.modelScale, as
  `BezgelorWorld.Spell.Unit` reads a creature; a creature with no model uses
  the unit default of 1.0, scaled). A record's `trigger` (`radius`,
  `center_height`, the centre's height above the spawn point) overrides that
  where the generic model value is not the size the player sees: the
  holoring's model is a generic 1 m, its ring 17.6 m across.

  A mounted rider whose segment passes within 3 times a pad's radius
  without firing it logs a `[SpeedPad] ... near miss` debug line with the
  closest distance, the player's position after the move and the trigger's
  centre, once per `cooldown/1` per pad, so a client test can tune a radius
  (or place a miss) from the log.

  The pad's spell is cast by the rider on itself: the boost spells target the
  caster (targetFlags 1: 82500, 88618, the holoring tiers) or the caster as
  primary target (targetFlags 2: 85424's MountSpeedMultiplier row), so the
  rider is the caster of the pad's own spell. It goes through the ordinary
  cast path, and the spell's UnitPropertyModifier on MountSpeedMultiplier
  (191) reaches the client as the usual property update
  (`Zone.Instance.send_modified_property/3`). The holoring's tier proxy
  (85483) casts the highest Power Boost tier whose prerequisite the rider
  meets, as the spell data says.

  **Jump pads.** The ramps of the courses (kind "jump_pad", `:jump_pads`) are units with no body
  (captured as NonPlayer): a rider is meant to be launched, not to drive up them. The pad casts the
  jump of its apex, and the rider's client makes the jump from the ForcedMove row in ServerSpellGo
  (`BezgelorWorld.Spell.SupportEffects`).

  **On foot.** A pad whose record says `on_foot: true` fires for a player who is not mounted too:
  the Loftite Crystals of Algoroc's Loftite Cliffs (Creature2 13120), which give the cliffs' jump
  buff (Spell4 29931, JumpHeight) to a player who jumps through one (a guess, see the record's
  basis). Every other pad needs a mount.

  A pad fires at most once per `cooldown/1` per player, so one crossing casts
  once (a player who stops on a pad doesn't get a cast per movement packet).

  ## Touch pickups

  Records with `on_foot` fire for any player who touches them, mounted or not
  (designed, docs/design/designed-values.md, "Speed pads"):

    * the Speed Boost critters (Creature2 62476, the small burning figures of
      the Northern Wilds Landing Site, Levian Bay and Blighthaven, 84 spawns):
      retail gave each its aura (72260, castMethod Aura, never ending), which
      proxies the boost (72259, MoveSpeedMultiplier x2.0 for 5 s) on one unit
      per execution; nothing in the client tables links the creature to the
      aura, so the touch is detected here. They walk patrol paths (`moving`):
      the trigger is the creature's current position. A critter that boosted a
      player leaves (`despawn`, as its despawn spell 72261, a DespawnUnit on
      the caster, does) and comes back after its
      spawn's respawn time (300 s);
    * the Explorer path's trail markers (47945 Trailblazing, 49872 Skyblazing,
      60274 Cloudblazing, 54101 a Grimvault special node): each casts the spell
      of its own internal name, for an Explorer (`path` "explorer").
  """

  require Logger

  alias BezgelorCore.AI
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{Creatures, Discoveries}

  # The shortest interval between two casts of one pad on one player, for a
  # spell whose own effects name no duration (the holoring's tier proxy).
  @default_cooldown_ms 1_000
  # A segment within this many radii of a pad, not firing it, is a near miss.
  @near_miss_factor 3
  # The side (m) of the squares the standing pads are kept in (`install/2`), and the margin added to a
  # near miss's reach when picking squares.
  @square 32.0
  @square_margin 1.0

  @type pad :: %{
          guid: non_neg_integer(),
          creature_id: non_neg_integer(),
          spell4_id: non_neg_integer(),
          position: {float(), float(), float()},
          radius: float(),
          cooldown_ms: non_neg_integer(),
          kind: String.t() | nil,
          on_foot: boolean(),
          moving: boolean(),
          despawn: boolean(),
          path: String.t() | nil,
          center_height: float()
        }

  @doc "Is the feature on? `config :bezgelor_world, :speed_pads, false` turns it off."
  @spec enabled?() :: boolean()
  def enabled?, do: Application.get_env(:bezgelor_world, :speed_pads, true)

  # The jump pads (records of kind "jump_pad") have their own switch, `:jump_pads`.
  defp switched_on?(%{kind: "jump_pad"}),
    do: Application.get_env(:bezgelor_world, :jump_pads, true) == true

  defp switched_on?(_record), do: true

  @doc """
  The live pads of a zone's creatures: one entry per spawned pad creature, with
  its guid, spell, position and radius. Empty when the feature is off or the
  zone has none.
  """
  @spec index(Creatures.t()) :: [pad()]
  def index(%Creatures{} = creatures) do
    if enabled?() do
      for creature <- Creatures.list(creatures), pad = pad_of(creature), pad != nil, do: pad
    else
      []
    end
  end

  @doc """
  `state` with the zone's pads: the list (`:speed_pads`, `index/1`) and, for `near/3`, the standing
  ones by the #{trunc(@square)} m square of the ground they stand in (`:speed_pad_grid`). Both are set
  together, so that the squares never describe another list.
  """
  @spec install(map(), [pad()]) :: map()
  def install(state, pads),
    do: Map.merge(state, %{speed_pads: pads, speed_pad_grid: grid(pads)})

  defp grid(pads) do
    {moving, standing} =
      pads
      |> Enum.with_index()
      |> Enum.split_with(fn {pad, _order} -> Map.get(pad, :moving, false) end)

    widest = Enum.reduce(standing, 0.0, fn {pad, _}, widest -> max(widest, pad.radius) end)

    %{
      moving: moving,
      squares:
        Enum.group_by(standing, fn {%{position: {x, _, z}}, _} -> {square(x), square(z)} end),
      # How far from a segment a pad can matter at all (a near miss of the widest pad).
      reach: @near_miss_factor * widest + @square_margin
    }
  end

  defp square(v), do: floor(v / @square)

  @doc """
  The pads a move from `from` to `to` can cross or nearly miss, in the order of the zone's list: the
  standing ones of the squares about the segment, and every moving one (it is not where its list
  entry says).
  """
  @spec near(map(), tuple(), tuple()) :: [pad()]
  def near(%{speed_pad_grid: %{} = grid}, {x1, _, z1}, {x2, _, z2}) do
    %{moving: moving, squares: squares, reach: reach} = grid
    xs = square(min(x1, x2) - reach)..square(max(x1, x2) + reach)//1
    zs = square(min(z1, z2) - reach)..square(max(z1, z2) + reach)//1

    standing =
      if Range.size(xs) * Range.size(zs) > map_size(squares) do
        # A move across much of the map: fewer squares hold pads than the segment's box covers.
        for {_square, entries} <- squares, entry <- entries, do: entry
      else
        for x <- xs, z <- zs, entry <- Map.get(squares, {x, z}, []), do: entry
      end

    case standing do
      [] -> Enum.map(moving, &elem(&1, 0))
      _ -> (standing ++ moving) |> List.keysort(1) |> Enum.map(&elem(&1, 0))
    end
  end

  def near(state, _from, _to), do: Map.get(state, :speed_pads, [])

  @doc "The boost record of pad creature `creature_id` (the designed data), or nil."
  @spec record(non_neg_integer()) :: map() | nil
  def record(creature_id) do
    case Store.get_speed_pad(creature_id) do
      {:ok, pad} -> pad
      :error -> nil
    end
  end

  @doc """
  The trigger radius of pad creature `creature_id`: its record's
  `trigger.radius` when the record names one, else its model hit radius times
  its model scale, or `1.0` (the unit default) scaled when the creature names
  no model.
  """
  @spec radius(non_neg_integer()) :: float()
  def radius(creature_id) do
    case trigger(creature_id, :radius) do
      radius when is_number(radius) and radius > 0 -> radius / 1
      _ -> model_radius(creature_id)
    end
  end

  @doc """
  How far above the spawn point the trigger sphere of pad creature
  `creature_id` is centred: its record's `trigger.center_height`, else 0.0.
  """
  @spec center_height(non_neg_integer()) :: float()
  def center_height(creature_id) do
    case trigger(creature_id, :center_height) do
      height when is_number(height) -> height / 1
      _ -> 0.0
    end
  end

  defp trigger(creature_id, key) do
    case record(creature_id) do
      %{trigger: %{} = trigger} -> Map.get(trigger, key)
      _ -> nil
    end
  end

  # The unit's hit radius (BezgelorWorld.Spell.Unit.hit_radius/1), the one rule for every creature.
  defp model_radius(creature_id), do: Unit.hit_radius(creature_id)

  @doc """
  The shortest interval between two casts of the pad's spell on one player: the
  longest Spell4Effects duration the spell puts on the rider, at least
  `#{@default_cooldown_ms}` ms. A boost that lasts 3 s can't be stacked by
  stopping on its pad; the holoring's tier proxy has no duration of its own, so
  a rider who crosses it again after the tiers' 6 s can raise the tier.
  """
  @spec cooldown(non_neg_integer()) :: non_neg_integer()
  def cooldown(spell4_id) do
    spell4_id
    |> Store.get_spell4_effects()
    |> Enum.map(&(Map.get(&1, :durationTime) || 0))
    |> Enum.max(fn -> 0 end)
    |> max(@default_cooldown_ms)
  end

  @doc """
  The pads the segment from `from` to `to` passes within their radius of
  (3D distance from the point to the segment; `to` alone counts too, so a move
  of length 0 on a pad still fires).
  """
  @spec crossed([pad()], tuple(), tuple()) :: [pad()]
  def crossed(pads, from, to), do: pads |> measure(from, to) |> within_radius()

  @doc """
  The pads the segment from `from` to `to` passes near without crossing:
  `{pad, closest distance}` for each pad farther than its radius and within
  #{@near_miss_factor} times it.
  """
  @spec near_misses([pad()], tuple(), tuple()) :: [{pad(), float()}]
  def near_misses(pads, from, to), do: pads |> measure(from, to) |> nearly()

  @doc "Did the movement cross the same trigger sphere used for a stationary speed pad?"
  @spec crossed_sphere?(tuple(), tuple(), tuple(), float()) :: boolean()
  def crossed_sphere?(from, to, position, radius),
    do: segment_distance(from, to, position) <= radius

  # Each pad's distance from the segment, worked out once for both rules.
  defp measure(pads, from, to),
    do: Enum.map(pads, &{&1, segment_distance(from, to, &1.position)})

  defp within_radius(measured),
    do: for({pad, distance} <- measured, distance <= pad.radius, do: pad)

  defp nearly(measured) do
    for {pad, distance} <- measured,
        distance > pad.radius and distance <= @near_miss_factor * pad.radius,
        do: {pad, distance}
  end

  @doc """
  Player `guid` moved from `from` to `to`: each live pad the segment crosses
  casts its spell on the player (`cast.(state, spell4_id)`), at most once per
  `cooldown/1` per pad. The pads it fired and their cooldowns are kept in the
  player's info (`:speed_pads`, `%{pad_guid => until}`), and dropped when the
  player leaves it with the rest of its zone state. A live pad the segment
  passes near without crossing logs a near-miss debug line, rate-limited the
  same way (`:speed_pad_near_misses`).

  A hoverboard pad fires for a mounted player, a touch pickup (`on_foot`) for
  any player, an Explorer's marker (`path` "explorer") for an Explorer only. A
  moving pad is where its creature is now; one that leaves after use (`despawn`)
  is despawned by `despawn.(state, pad_guid)` after its cast.
  """
  @spec moved(
          map(),
          non_neg_integer(),
          tuple(),
          tuple(),
          (map(), non_neg_integer() -> map()),
          (map(), non_neg_integer() -> map())
        ) :: map()
  def moved(state, guid, from, to, cast, despawn \\ fn state, _pad_guid -> state end) do
    case state.player_info[guid] do
      # Carried here by a teleport (`arrived/2`): the straight line from where it was is not a path it took.
      %{speed_pad_arrived: true} = info ->
        state = put_in(state.player_info[guid], Map.delete(info, :speed_pad_arrived))
        check_move(state, guid, to, to, cast, despawn)

      _ ->
        check_move(state, guid, from, to, cast, despawn)
    end
  end

  @doc """
  Player `guid` was carried within the zone (an in-world teleport): its next move (the arrival) is
  checked at the place it lands only, not along the straight line from where it stood, which could cross
  a pad anywhere between the two (round 11: a teleport in Celestion logged a near miss on a Jumpshroom
  it passed over).
  """
  @spec arrived(map(), non_neg_integer()) :: map()
  def arrived(state, guid) do
    case state.player_info[guid] do
      %{} = info -> put_in(state.player_info[guid], Map.put(info, :speed_pad_arrived, true))
      _ -> state
    end
  end

  @doc "The arrival's move is done (or there was none): the mark `arrived/2` set goes."
  @spec landed(map(), non_neg_integer()) :: map()
  def landed(state, guid) do
    case state.player_info[guid] do
      %{speed_pad_arrived: _} = info ->
        put_in(state.player_info[guid], Map.delete(info, :speed_pad_arrived))

      _ ->
        state
    end
  end

  defp check_move(state, guid, from, to, cast, despawn) do
    with [_ | _] = pads <- near(state, from, to),
         %{ghost: nil} = info <- Map.get(state.player_info, guid),
         now = System.monotonic_time(:millisecond),
         [_ | _] = pads <- for_player(state, pads, info, now) do
      measured = measure(pads, from, to)
      state = log_near_misses(state, guid, info, nearly(measured), to, now)
      info = state.player_info[guid]

      fired =
        measured
        |> within_radius()
        |> Enum.filter(&live?(state, &1))
        |> due(info, :speed_pads, now)

      if fired == [], do: state, else: fire(state, guid, info, fired, cast, despawn)
    else
      _ -> state
    end
  end

  # The pads that fire for this player, each where it is now: a hoverboard pad or holoring for a
  # mounted rider, a touch pickup for anyone, an Explorer's marker for an Explorer.
  defp for_player(state, pads, info, now) do
    for pad <- pads,
        Map.get(pad, :on_foot, false) or Map.get(info, :mount) != nil,
        path_matches?(Map.get(pad, :path), info),
        located = located(state, pad, now),
        located != nil,
        do: located
  end

  defp path_matches?(nil, _info), do: true

  defp path_matches?("explorer", info) do
    case Map.get(info, :path) do
      %{active: active} -> Discoveries.explorer?(active)
      _ -> false
    end
  end

  defp path_matches?(_path, _info), do: false

  # A moving pad (a critter on its patrol) is at its creature's current position, raised by its
  # centre height; nil while the creature is dead, despawned or gone. A pad that stays put is at
  # its index entry's position.
  defp located(state, %{moving: true} = pad, now) do
    case Creatures.get(state.zone_creatures, pad.guid, now) do
      nil ->
        nil

      creature ->
        if AI.dead?(creature.ai) or Map.get(creature, :despawned, false) do
          nil
        else
          {x, y, z} = creature.entity.position
          %{pad | position: {x, y + Map.get(pad, :center_height, 0.0), z}}
        end
    end
  end

  defp located(_state, pad, _now), do: pad

  defp fire(state, guid, info, fired, cast, despawn) do
    fired_pads = Enum.map(fired, & &1.pad)

    Logger.debug(
      "[SpeedPad] #{guid} crosses #{Enum.map_join(fired_pads, ", ", & &1.creature_id)} " <>
        "in world #{state.zone_id}"
    )

    :telemetry.execute([:bezgelor, :speed_pad, :crossed], %{count: length(fired_pads)}, %{
      creature_ids: Enum.map(fired_pads, & &1.creature_id),
      spell4_ids: Enum.map(fired_pads, & &1.spell4_id),
      world_id: state.zone_id
    })

    state = put_in(state.player_info[guid], remember(info, :speed_pads, fired))

    Enum.reduce(fired_pads, state, fn pad, state ->
      state = cast.(state, pad.spell4_id)
      if Map.get(pad, :despawn, false), do: despawn.(state, pad.guid), else: state
    end)
  end

  # A debug line for each live pad the rider passed near without firing, at
  # most once per the pad's cooldown per player.
  defp log_near_misses(state, guid, info, nearly, to, now) do
    near = for {pad, distance} <- nearly, live?(state, pad), do: {pad, distance}

    distances = Map.new(near, fn {pad, distance} -> {pad.guid, distance} end)

    case near |> Enum.map(&elem(&1, 0)) |> due(info, :speed_pad_near_misses, now) do
      [] ->
        state

      logged ->
        for %{pad: pad} <- logged do
          Logger.debug(
            "[SpeedPad] #{guid} near miss #{pad.creature_id} at " <>
              "#{Float.round(distances[pad.guid] / 1, 2)} m (radius #{pad.radius}) " <>
              "in world #{state.zone_id}: player at #{point(to)}, trigger at #{point(pad.position)}"
          )
        end

        put_in(state.player_info[guid], remember(info, :speed_pad_near_misses, logged))
    end
  end

  defp point({x, y, z}),
    do: "(#{Float.round(x / 1, 1)}, #{Float.round(y / 1, 1)}, #{Float.round(z / 1, 1)})"

  defp remember(info, key, entries) do
    Map.put(
      info,
      key,
      Enum.reduce(entries, Map.get(info, key, %{}), fn %{pad: pad, until: until}, acc ->
        Map.put(acc, pad.guid, until)
      end)
    )
  end

  defp live?(state, pad) do
    case Creatures.get(state.zone_creatures, pad.guid, System.monotonic_time(:millisecond)) do
      nil -> false
      creature -> not AI.dead?(creature.ai) and not Map.get(creature, :despawned, false)
    end
  end

  # Pads not on cooldown (in the player's info under `key`) for this player,
  # with when each may fire again.
  defp due(pads, info, key, now) do
    cooldowns = Map.get(info, key, %{})

    for pad <- pads,
        not (is_integer(Map.get(cooldowns, pad.guid)) and Map.get(cooldowns, pad.guid) > now),
        do: %{pad: pad, until: now + pad.cooldown_ms}
  end

  defp pad_of(creature) do
    creature_id = creature.entity.creature_id

    with record when record != nil <- record(creature_id),
         true <- switched_on?(record) do
      height = center_height(creature_id)
      spell4_id = record[:spell4_id] || record[:spell4Id]

      %{
        guid: creature.entity.guid,
        creature_id: creature_id,
        spell4_id: spell4_id,
        position: pad_position(creature, height),
        radius: radius(creature_id),
        cooldown_ms: cooldown(spell4_id),
        kind: Map.get(record, :kind),
        on_foot: Map.get(record, :on_foot) == true,
        moving: Map.get(record, :moving) == true,
        despawn: Map.get(record, :despawn) == true,
        path: Map.get(record, :path),
        center_height: height
      }
    else
      _ -> nil
    end
  end

  # The trigger's centre: the spawn point, raised by the record's `center_height`.
  defp pad_position(creature, height) do
    {x, y, z} = Map.get(creature, :spawn_position) || creature.entity.position
    {x, y + height, z}
  end

  # Distance from `point` to the segment `from`-`to` (0 when the segment has no length).
  defp segment_distance({x1, y1, z1}, {x2, y2, z2}, {px, py, pz}) do
    dx = x2 - x1
    dy = y2 - y1
    dz = z2 - z1
    length2 = dx * dx + dy * dy + dz * dz

    t =
      if length2 == 0 do
        0.0
      else
        (((px - x1) * dx + (py - y1) * dy + (pz - z1) * dz) / length2)
        |> max(0.0)
        |> min(1.0)
      end

    distance({x1 + t * dx, y1 + t * dy, z1 + t * dz}, {px, py, pz})
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
end
