defmodule BezgelorWorld.Spell.EsperProcs do
  @moduledoc """
  When the Esper procs whose proc trigger the server fires for no other row happen. No client or
  NexusForever source names the triggers (`BezgelorWorld.Spell.Procs`), so each is read from the
  spell's own tooltip, for that spell alone, and is designed.

    * Psi Charge (51963, put on by the tier 8 Telekinetic Strike and Psychic Frenzy; report 862):
      trigger 27, read as "a spell of the holder landed". Its condition (22150) is three stacks of
      Psi Charge (51964), so it is fired when a stack lands: "at 3 stacks gain an additional Psi
      Point" (text 507478). Switch: `config :bezgelor_world, :psi_charge_point, false`.
    * Mental Overflow (the AMP's 41594; report 386): trigger 10, read as "the holder's cast
      executed". The row names the finishers (spell group 236): "casting a Finisher will consume
      Mental Overflow" (text 364214). Fired after the finisher has paid its Psi Points, so the
      points it gives back are not spent by that cast. Switch:
      `config :bezgelor_world, :mental_overflow_use, false`.
    * B-I-N-G-O (41579; report 593) and Quick Response (61006; report 590): trigger 49, read as
      "the holder landed a critical hit". Their rows name the builders (group 235) and the damage
      finishers (252), as their tooltips do (texts 364171, 530840). Damage ticks can qualify when
      their source belongs to the listener's group.
    * Follow Through (56992; report 179): trigger 27, a hit of the assault finishers (group 608;
      text 531416).
    * True Sight (57786; report 583): trigger 95, a Resource1 point gained (the client's unused
      row 27990 is named "OnResource1Gain test" and carries it). Its condition (23651) is three
      or more points (text 533085). These four: `config :bezgelor_world, :esper_amp_procs, false`.
  """

  @resource1 6

  @doc "Did a spell raise Resource1 (the vitals before and after), with the AMP procs on?"
  @spec resource_gained?(map(), map()) :: boolean()
  def resource_gained?(before, after_) do
    Map.get(after_, @resource1, 0.0) > Map.get(before, @resource1, 0.0) and
      Application.get_env(:bezgelor_world, :esper_amp_procs, true)
  end

  @doc "The trigger an Esper AMP's proc takes from a hit, or nil."
  @spec hit_trigger(atom()) :: atom() | nil
  def hit_trigger(hit) do
    if Application.get_env(:bezgelor_world, :esper_amp_procs, true),
      do:
        Map.get(
          %{
            dealt_damage: :spell_landed,
            dealt_crit: :crit_landed,
            dealt_periodic_crit: :crit_landed
          },
          hit
        )
  end

  @doc "Is the proc on the Esper's casts (Mental Overflow's) switched on?"
  @spec cast_procs?() :: boolean()
  def cast_procs?, do: Application.get_env(:bezgelor_world, :mental_overflow_use, true)

  @psi_charge_stack 51_964

  @doc """
  Did a Psi Charge stack just land on the Esper that gave it (`aura` on `target`, from `caster`),
  so that its proc is due?
  """
  @spec psi_charge_landed?(non_neg_integer(), non_neg_integer(), map()) :: boolean()
  def psi_charge_landed?(caster, target, %{spell4_id: @psi_charge_stack}) when caster == target,
    do: Application.get_env(:bezgelor_world, :psi_charge_point, true)

  def psi_charge_landed?(_caster, _target, _aura), do: false
end
