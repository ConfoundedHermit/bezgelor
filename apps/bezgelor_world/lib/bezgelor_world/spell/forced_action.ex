defmodule BezgelorWorld.Spell.ForcedAction do
  @moduledoc """
  The verified Nano Skin: Lethal row of ForcedAction (24).

  Lethal gives attacks from stealth in spell group 333 a guaranteed crit
  (row 146910, client tooltip 562203). Other modes are not enabled here.
  """

  alias BezgelorWorld.Spell.Auras

  @certainty 1_065_353_216

  @doc "The rule carried by a supported effect row, or nil."
  def rule(%{
        id: 146_910,
        effectType: 24,
        dataBits00: 1,
        dataBits01: 4_294_967_295,
        dataBits03: @certainty,
        dataBits04: 2,
        dataBits05: 333
      }),
      do: {:lethal_stealth_crit, 333}

  def rule(_effect), do: nil

  @doc "Project only ForcedAction auras onto a combat unit."
  def auras(auras),
    do: Map.filter(auras, fn {_id, aura} -> Map.has_key?(aura, :forced_action) end)

  @doc "The spell group empowered by Lethal's live stealth buff."
  def lethal_crit_group(auras, now) do
    Enum.find_value(auras, fn
      {_id, %{forced_action: {:lethal_stealth_crit, group}} = aura} ->
        unless Auras.expired?(aura, now), do: group

      _ ->
        nil
    end)
  end
end
