defmodule BezgelorWorld.PortalAbilityTest do
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  alias BezgelorWorld.{Portal, WorldManager}
  alias BezgelorWorld.Zone.Instance

  defmodule RefusingZone do
    use GenServer

    def start_link(name), do: GenServer.start_link(__MODULE__, nil, name: name)

    @impl true
    def init(nil), do: {:ok, nil}

    @impl true
    def handle_call({:spec_admin, _guid, _action, _claim}, _from, state),
      do: {:reply, {:error, :storage_unavailable}, state}
  end

  setup do
    id = System.unique_integer([:positive])
    connection = self()
    :ok = WorldManager.register_session(id, id, nil, connection)

    on_exit(fn -> WorldManager.unregister_session(id, connection) end)

    %{id: id}
  end

  test "a registered character still entering its zone is not edited offline", %{id: id} do
    assert {:error, :zone_unavailable} == Portal.ability_command(id, {:bonus, 3, 4})
  end

  test "an online zone's error is returned without retrying offline", %{id: id} do
    start_supervised!({RefusingZone, Instance.via_tuple(id, 1)})
    :ok = WorldManager.set_entity_guid(id, id)
    :ok = WorldManager.update_session_zone(id, id, 1)

    assert {:error, :storage_unavailable} == Portal.ability_command(id, {:bonus, 3, 4})
  end

  test "a zone that disappeared is not treated as an offline character", %{id: id} do
    :ok = WorldManager.set_entity_guid(id, id)
    :ok = WorldManager.update_session_zone(id, id, 1)

    assert {:error, :zone_unavailable} == Portal.ability_command(id, {:bonus, 3, 4})
  end
end
