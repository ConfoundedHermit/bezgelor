defmodule BezgelorWorld.Spell.ForcedActionTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.ForcedAction

  @moduletag :no_client_data

  @lethal %{
    id: 146_910,
    effectType: 24,
    dataBits00: 1,
    dataBits01: 4_294_967_295,
    dataBits03: 1_065_353_216,
    dataBits04: 2,
    dataBits05: 333
  }

  test "Lethal exposes the matching spell group only while its stealth buff is live" do
    assert ForcedAction.rule(@lethal) == {:lethal_stealth_crit, 333}
    refute ForcedAction.rule(%{@lethal | dataBits05: 334})
    refute ForcedAction.rule(%{@lethal | id: 230_421})

    auras = %{1 => %{forced_action: ForcedAction.rule(@lethal), expires_at: 60}}
    assert ForcedAction.lethal_crit_group(auras, 59) == 333
    refute ForcedAction.lethal_crit_group(auras, 60)
    refute ForcedAction.lethal_crit_group(%{}, 59)
  end
end
