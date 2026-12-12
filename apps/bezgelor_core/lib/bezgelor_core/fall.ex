defmodule BezgelorCore.Fall do
  @moduledoc """
  Finding falls in a player's movement, and what one costs. The client sends no
  fall of its own, so the server reads it from the positions.

  A fall is a run of steps that each go down at least `min_speed` (faster than any
  stairs or slope can be walked), that is clear of the ground somewhere on the way
  and ends on it. Anything else ends the run without a cost: a rise or a slow
  step, a jump too fast to be movement (a teleport), too much sideways speed, a
  gap in the positions.

  The height and the share per metre are designed; no client table, capture or
  archive gives retail's (docs/design/designed-values.md, "Fall damage"). The
  scaling by FallingDamageMultiplier is the client data's. The detection errs
  towards no damage.
  """

  # Metres per second downwards that make a step part of a fall, and the most a
  # fall can be: beyond it the player was moved.
  @min_speed 10.0
  @max_speed 90.0
  @max_sideways_speed 30.0
  # Positions closer in time than this count as this far apart (network bunching).
  @min_step_ms 50
  @max_gap_ms 1_500
  # Fast steps a fall needs: one big step is a teleport, not a fall.
  @min_steps 3
  # Metres above the ground the fall must have been, and how close it must end.
  @clearance 5.0
  @landed 2.0

  # Metres of fall that cost nothing, the share of maximum health per metre beyond
  # them, and the most one fall takes. The first two are guesses (no client table,
  # capture or archive gives them). The share runs up to all the health and a fall
  # can kill, as a retail fall could (the client's PvP kill board has a Falling
  # death; the owner's decision of 2026-12-07).
  @safe_drop 15.0
  @per_metre 0.025
  @max_share 1.0

  @doc "Fast steps a fall needs."
  @spec min_steps() :: pos_integer()
  def min_steps, do: @min_steps

  @doc "Metres above the terrain a fall must have been somewhere."
  @spec clearance() :: float()
  def clearance, do: @clearance

  @doc "Could this descent still land on the next movement step?"
  @spec pending?(t() | nil, integer()) :: boolean()
  def pending?(%{steps: steps, ms: last_ms}, ms), do: steps > 0 and ms - last_ms <= @max_gap_ms
  def pending?(_, _ms), do: false

  @doc "Metres of fall that cost nothing."
  @spec safe_drop() :: float()
  def safe_drop, do: @safe_drop

  @typedoc "The last position and its time, and the fall under way."
  @type t :: %{
          at: {number(), number(), number()},
          ms: integer(),
          top: number() | nil,
          steps: non_neg_integer(),
          clear?: boolean()
        }

  @doc "A tracker that knows only where the player is."
  @spec new({number(), number(), number()}, integer()) :: t()
  def new(at, ms), do: %{at: at, ms: ms, top: nil, steps: 0, clear?: false}

  @doc """
  Take the next position. `ground` gives the ground height under `{x, z}` (nil
  when unknown, and then nothing is a fall); it is only asked during a fast
  descent. Returns the tracker and the metres fallen, or nil.
  """
  @spec step(t() | nil, {number(), number(), number()}, integer(), (number(), number() ->
                                                                      number() | nil)) ::
          {t(), float() | nil}
  def step(nil, position, ms, _ground), do: {new(position, ms), nil}

  def step(tracker, {x, y, z} = position, ms, ground) do
    {last_x, last_y, last_z} = tracker.at
    elapsed = ms - tracker.ms
    seconds = max(elapsed, @min_step_ms) / 1000
    down = (last_y - y) / seconds
    sideways = :math.sqrt((x - last_x) * (x - last_x) + (z - last_z) * (z - last_z)) / seconds

    cond do
      elapsed > @max_gap_ms or down > @max_speed or sideways > @max_sideways_speed ->
        {new(position, ms), nil}

      down >= @min_speed ->
        falling(
          %{tracker | top: tracker.top || last_y, steps: tracker.steps + 1},
          position,
          ms,
          ground
        )

      # The last, shorter step onto the ground.
      tracker.steps >= @min_steps and y <= last_y ->
        {new(position, ms), landing(tracker, position, ground.(x, z))}

      true ->
        {new(position, ms), nil}
    end
  end

  defp falling(tracker, {x, y, z} = position, ms, ground) do
    height = ground.(x, z)
    tracker = %{tracker | at: position, ms: ms}
    tracker = if height && y - height >= @clearance, do: %{tracker | clear?: true}, else: tracker

    case tracker.steps >= @min_steps && landing(tracker, position, height) do
      drop when is_float(drop) -> {new(position, ms), drop}
      _ -> {tracker, nil}
    end
  end

  defp landing(%{clear?: true, top: top}, {_x, y, _z}, height) when is_number(height) do
    if abs(y - height) <= @landed, do: (top - y) / 1
  end

  defp landing(_tracker, _position, _height), do: nil

  @doc """
  The health a fall of `drop` metres takes from a player at `health` of
  `max_health`, scaled by the player's FallingDamageMultiplier (`multiplier`,
  1.0 by default; the Explorer's Safe Fall makes it 0.7, 0.55 or 0.4). At most
  `health`: a fall that takes it all kills (`lethal?/4`).
  """
  @spec damage(number(), non_neg_integer(), pos_integer(), number()) :: non_neg_integer()
  def damage(drop, health, max_health, multiplier \\ 1.0) do
    share = min(max(drop - @safe_drop, 0) * @per_metre, @max_share)
    amount = max(trunc(max_health * share * multiplier), 0)
    min(amount, max(health, 0))
  end

  @doc "Does a fall of `drop` metres take all of `health`?"
  @spec lethal?(number(), non_neg_integer(), pos_integer(), number()) :: boolean()
  def lethal?(drop, health, max_health, multiplier \\ 1.0),
    do: health > 0 and damage(drop, health, max_health, multiplier) >= health
end
