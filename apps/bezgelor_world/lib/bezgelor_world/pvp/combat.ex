defmodule BezgelorWorld.Pvp.Combat do
  @moduledoc """
  The player-versus-player rules of a battleground for the spell pipeline,
  pure, on the units it works with (`BezgelorWorld.Spell.Unit` maps). The zone
  marks a member's unit with `pvp_team` (0 Red, 1 Blue) and `pvp_active`
  (the match is in progress) when it builds the unit (`Zone.PvpHooks.unit_fields/2`).

  Players cannot attack players in NexusForever (`Player.CanAttack` is always
  false) and here only duel opponents (`Zone.Duels`) and, new, members of
  opposite teams of a running match can. A player's pets and minions count as
  their owner's.

  PvP Power and PvP Defense ratings and percentage offsets change damage and
  healing between players of a match (`Pvp.Rules.power_factor/4`, designed).
  """

  alias BezgelorWorld.Pvp.Rules

  # UnitProperty2 PvPOffensiveRating, PvPDefensiveRating.
  @offense 48
  @defense 49
  @offense_offset 166
  @defense_offset 167

  @doc "May `caster` hurt `victim`? Both in a running match, on opposite teams."
  @spec hostile?(map(), map()) :: boolean()
  def hostile?(victim, caster) do
    active?(victim) and active?(caster) and
      Map.get(victim, :pvp_team) != Map.get(caster, :pvp_team)
  end

  @doc "Are the two in the same match on opposite teams (running or not)? Heals and buffs are refused across it."
  @spec opposed?(map(), map()) :: boolean()
  def opposed?(a, b) do
    ta = Map.get(a, :pvp_team)
    tb = Map.get(b, :pvp_team)
    ta != nil and tb != nil and ta != tb
  end

  defp active?(unit), do: Map.get(unit, :pvp_active, false) == true and Map.get(unit, :pvp_team) != nil

  @doc "The factor to multiply a damage hit between two players of a match by (1.0 outside a match)."
  @spec damage_factor(map(), map()) :: float()
  def damage_factor(attacker, victim) do
    if hostile?(victim, attacker) do
      offsets = {property(attacker, @offense_offset), property(victim, @defense_offset)}

      Rules.power_factor(
        property(attacker, @offense),
        property(victim, @defense),
        level(attacker),
        offsets
      )
    else
      1.0
    end
  end

  @doc "The factor for a heal from `caster` on `target` (PvP Power adds to healing in a match)."
  @spec heal_factor(map(), map()) :: float()
  def heal_factor(caster, target) do
    team = Map.get(caster, :pvp_team)

    if team != nil and team == Map.get(target, :pvp_team) do
      offset = property(caster, @offense_offset)
      Rules.heal_factor(property(caster, @offense), level(caster), offset)
    else
      1.0
    end
  end

  defp property(unit, id), do: unit |> Map.get(:properties, %{}) |> Map.get(id, 0)
  defp level(unit), do: max(Map.get(unit, :level, 1) || 1, 1)
end
