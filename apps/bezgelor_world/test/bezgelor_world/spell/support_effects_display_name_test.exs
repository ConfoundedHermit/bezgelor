defmodule BezgelorWorld.Spell.SupportEffectsDisplayNameTest do
  @moduledoc """
  ChangeDisplayName (82): the client renames the unit itself when the row is listed for it in
  ServerSpellGo (WildStar64.exe 1.7.8.16042: 0x140718120 has a case of its own for type 82,
  whose 0x1405d9db0 reads the row's `dataBits00` text and sets it as the target unit's name).
  "Freeing Scanbot" (Spell4 31094, row 57386): the Trapped Scanbot becomes "Scanbot" (213169).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.SupportEffects

  @change_display_name 0x52

  test "a ChangeDisplayName row is listed for its target in ServerSpellGo" do
    target = %{unit: %{guid: 1}, effects: []}

    effect = %{
      id: 57_386,
      effectType: @change_display_name,
      targetFlags: 2,
      flags: 2,
      dataBits00: 213_169
    }

    {[applied], [], []} =
      SupportEffects.apply(
        @change_display_name,
        effect,
        7,
        target,
        0,
        %{id: 31_094},
        %{guid: 2},
        [],
        {[target], [], []}
      )

    assert [%{entry: %{dataBits00: 213_169}, effect_unique_id: 7}] = applied.effects
  end

  test "the server only lists it: the client acts on it" do
    assert @change_display_name in SupportEffects.types()
    assert @change_display_name in SupportEffects.client_only_types()
  end
end
