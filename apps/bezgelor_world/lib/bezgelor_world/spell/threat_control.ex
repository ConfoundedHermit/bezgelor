defmodule BezgelorWorld.Spell.ThreatControl do
  @moduledoc false

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Auras

  @taunt 13
  @pacify 14
  # Build 16042 uses this additional-data row for all ranks of Atomic Surge,
  # Razor Storm and Hyper Wave. dataInt00 = 1 alone also occurs on true Taunts.
  @intimidate_row 171

  def aura_fields(cc, effect) when cc in [@taunt, @pacify] do
    id = Map.get(effect, :dataBits07)

    case Store.cc_state_additional_data(id) do
      %{ccStatesId: ^cc} when cc == @taunt and id == @intimidate_row ->
        %{threat_match: true}

      %{ccStatesId: ^cc, dataFloat00: factor}
      when is_number(factor) and factor > 0 and factor < 1 ->
        %{damage_factor: factor}

      _ ->
        %{}
    end
  end

  def aura_fields(_cc, _effect), do: %{}

  def damage_auras(auras) do
    for %{damage_factor: _factor} = aura <- Map.values(auras), do: aura
  end

  # Use the strongest applicable reduction rather than multiplying overlapping
  # control effects. Taunt spares its source, while Pacify protects its source.
  def damage_factor(auras, target, now) do
    Enum.reduce(auras, 1.0, fn aura, factor ->
      if protects?(aura, target) and not Auras.expired?(aura, now),
        do: min(factor, aura.damage_factor),
        else: factor
    end)
  end

  defp protects?(%{cc_state: @taunt, caster_guid: source}, target), do: source != target
  defp protects?(%{cc_state: @pacify, caster_guid: source}, target), do: source == target
  defp protects?(_aura, _target), do: false
end
