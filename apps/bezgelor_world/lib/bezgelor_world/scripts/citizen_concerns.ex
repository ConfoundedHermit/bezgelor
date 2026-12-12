defmodule BezgelorWorld.Scripts.CitizenConcerns do
  @moduledoc """
  The City Hall Delivery crate (Creature2 25284) applies Carrying Rakon's Crate
  (Spell4 31098), an aura with no expiry. Remove it when Citizen Concerns is
  successfully turned in.
  """
  use BezgelorWorld.Script, quest: 3751

  @completed 3
  @carry_spell 31_098

  @impl true
  def on_quest_state_change(%{guid: guid}, 3751, @completed, _old, _ctx),
    do: [{:remove_aura, guid, @carry_spell}]

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok
end
