defmodule BezgelorWorld.Handler.StunBreakoutHandler do
  @moduledoc """
  ClientCCStateStunUpdate (0x00C3): the latched directional taps and the
  current held directions, one byte each.
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorWorld.Zone.Instance

  @impl true
  def handle(<<pressed, held>>, state) do
    session = state.session_data

    with world_id when is_integer(world_id) <- session[:world_id],
         guid when is_integer(guid) <- session[:entity_guid] do
      Instance.stun_keys({world_id, session[:instance_id] || 1}, guid, pressed, held)
    end

    {:ok, state}
  end

  def handle(_payload, state), do: {:ok, state}
end
