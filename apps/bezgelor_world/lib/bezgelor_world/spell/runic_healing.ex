defmodule BezgelorWorld.Spell.RunicHealing do
  @moduledoc """
  The build 16042 stationary Runic Healing bonuses (tooltips 316193 and 568214).
  The Spellslinger On Start helpers modify only Runic Healing's primary spell
  effect (652 and 653) and displayed Tier 8's first Focus cost (529).
  """

  alias BezgelorWorld.Zone.BoardTrail

  @on_start 69_704
  @tier_eight [49_584, 52_715]
  @primary_heals Map.new(
                   [{38_507, 89_598}] ++
                     Enum.zip(49_577..49_584, 117_478..117_520//6) ++
                     Enum.zip(52_707..52_715, 124_748..124_780//4)
                 )

  # Like the hoverboard trail, infer stopping from the last changed position
  # accepted by the zone. Rotation-only updates don't change that timestamp.
  @doc false
  def stationary?(nil, _now), do: true
  def stationary?(moved_at, now), do: now - moved_at >= BoardTrail.stop_ms()

  @doc false
  def tier_eight?(%{id: id}), do: tier_eight?(id)
  def tier_eight?(id), do: id in @tier_eight

  @doc false
  def heal_multiplier(%{id: row, effectType: 10, spellId: id}, unit)
      when is_integer(row) do
    # The tooltip increases the whole heal, including its Support Power part.
    if @primary_heals[id] == row and active?(unit), do: 1.15, else: 1.0
  end

  def heal_multiplier(_effect, _unit), do: 1.0

  @doc false
  def focus_costs([%{vital: 15, amount: 16} = focus | rest] = costs, spell4, unit) do
    if tier_eight?(spell4) and active?(unit), do: [%{focus | amount: 10} | rest], else: costs
  end

  def focus_costs(costs, _spell4, _unit), do: costs

  defp active?(%{type: :player, class: 7, runic_stationary?: true, auras: auras}),
    do: @on_start in auras

  defp active?(_unit), do: false
end
