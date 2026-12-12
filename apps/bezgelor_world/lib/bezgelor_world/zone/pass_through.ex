defmodule BezgelorWorld.Zone.PassThrough do
  @moduledoc """
  Whether a player's movement went through a pass-through unit: inert scenery that an
  objective says to move through (`BezgelorWorld.Quest.ObjectiveRules.pass_through_unit?/1`:
  the Primal Manifestations of the New Player Experience, the stasis fields of "Stasis,
  Interrupted", the Loftite Crystals, the Weave Knots, the Whimfibers).

  The client sends nothing for it. Such a unit has no activate spell and no activation
  prompt, and in player report 60 (a Dominion Medic jumping through the Primal
  Manifestations of "Deconstruct the Construct", 10523) the minute between accepting the
  quest and filing the report holds 128 ClientEntityCommand packets and no other message
  about any unit. So the server reads it from movement: each ClientEntityCommand's last
  SetPosition, as for the speed pads (`BezgelorWorld.Zone.SpeedPads`).

  ## The rule

  The unit is a column: a vertical cylinder about its spawn point. A player moving from A
  to B (two position updates) passes through it when the segment A-B enters the column
  (`crossed?/4`), so a player who runs or jumps through it between two updates still
  counts. The column's radius is the unit's hit radius (Creature2ModelInfo.hitRadius x
  Creature2.modelScale, NexusForever's InitialiseHitRadius; a creature that names no model
  has the unit default 1.0, scaled, as `SpeedPads` reads a pad) plus 2.0 m: the
  player's own hit radius (1.0, the unit default) and 1.0 m of slack. It reaches
  8.0 m above and below the spawn point. It is a column rather than a sphere because
  the spawn point is not where the player meets the unit: the Primal Manifestations stand
  4.7 to 5.1 m below the walkway the player crosses them on (the quest's own direction
  markers, WorldLocation2 51698 to 51700 of QuestDirection 2488, are that far straight
  above each spawn, and report 60 was filed standing at that height), and a jump takes the
  player further up; the stasis-field soldiers float 3 to 6 m above the ground. Both
  numbers are designed (docs/design/designed-values.md, Quests).

  A step longer than 20 m in one update is a relocation (a teleport, a projector),
  not a run: only where it ends counts.
  """

  alias BezgelorWorld.Spell.Unit

  # The player's own hit radius plus 1.0 m of slack, added to the unit's.
  @reach 2.0
  # How far above and below the unit's spawn point its column reaches.
  @height 8.0
  # A longer step is a relocation, not movement.
  @max_step 20.0

  @doc "The radius of the column of pass-through creature `creature_id` (see the moduledoc)."
  @spec radius(non_neg_integer()) :: float()
  def radius(creature_id), do: hit_radius(creature_id) + @reach

  @doc "How far above and below its spawn point a unit's column reaches."
  @spec height() :: float()
  def height, do: @height

  @doc "The creature's hit radius (`BezgelorWorld.Spell.Unit.hit_radius/1`)."
  @spec hit_radius(non_neg_integer()) :: float()
  def hit_radius(creature_id), do: Unit.hit_radius(creature_id)

  @doc """
  Did the movement from `from` to `to` enter the column of radius `radius` about the spawn
  point `unit` (`height` above and below it, `#{@height}` m by default; an approach unit's is
  `BezgelorWorld.Quest.ObjectiveRules.approach_height/1`)? A step longer than `#{@max_step}` m
  counts only where it ends.
  """
  @spec crossed?(tuple(), tuple(), tuple(), float(), float()) :: boolean()
  def crossed?(from, to, unit, radius, height \\ @height) do
    from = movement_start(from, to)
    {fx, fy, fz} = from
    {tx, ty, tz} = to
    {ux, uy, uz} = unit

    case horizontal_span({fx - ux, fz - uz}, {tx - fx, tz - fz}, radius) do
      nil ->
        false

      {t0, t1} ->
        # Height along the segment is linear: the span's lowest and highest points.
        y0 = fy + t0 * (ty - fy)
        y1 = fy + t1 * (ty - fy)
        min(y0, y1) <= uy + height and max(y0, y1) >= uy - height
    end
  end

  @doc "Start of the movement segment, or the destination alone for a relocation."
  @spec movement_start(tuple(), tuple()) :: tuple()
  def movement_start(from, to), do: if(distance(from, to) > @max_step, do: to, else: from)

  # The part {t0, t1} of the segment `offset + t * delta` (t in 0..1, horizontal x and z
  # relative to the unit) within `radius` of the unit, or nil.
  defp horizontal_span({ox, oz}, {dx, dz}, radius) do
    a = dx * dx + dz * dz
    c = ox * ox + oz * oz - radius * radius

    if a == 0 do
      # No horizontal movement (standing, or jumping straight up): all of it or none.
      if c <= 0, do: {0.0, 1.0}
    else
      b = 2 * (ox * dx + oz * dz)
      disc = b * b - 4 * a * c

      if disc >= 0 do
        root = :math.sqrt(disc)
        t0 = max((-b - root) / (2 * a), 0.0)
        t1 = min((-b + root) / (2 * a), 1.0)
        if t0 <= t1, do: {t0, t1}
      end
    end
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
end
