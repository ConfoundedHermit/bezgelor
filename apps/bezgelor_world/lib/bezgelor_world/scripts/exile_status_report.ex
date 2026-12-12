defmodule BezgelorWorld.Scripts.ExileStatusReport do
  @moduledoc """
  The Exile Status Report (Creature2 51022) in Greyshore. The client's "Read"
  interaction requires "Girrok Ate My Status Report" (8964) to be completed
  (Prerequisite 20950). Its generic activation has no readout of its own.

  The report text (LocalizedText 464282) describes the Exiles securing Greyshore.
  A paper story panel is our presentation of that text, not a captured retail packet.
  """
  use BezgelorWorld.Script, creature: [51_022]

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context

  @quest 8964
  @completed 3

  @impl true
  def on_activate(%{guid: player}, _unit, :activate, ctx) do
    if Context.quest_state(ctx, player, @quest) == @completed do
      panel = ServerStoryPanelCustomShow.new(:default, 464_282, duration_ms: 10_000, style: 1)
      [{:packet, player, panel}]
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
