defmodule BezgelorWorld.PortalAbilityTest do
  use BezgelorDb.DataCase
  @moduletag no_client_data: :database

  alias BezgelorCore.EntityId
  alias BezgelorDb.Characters
  alias BezgelorWorld.{Portal, WorldManager}
  alias BezgelorWorld.Zone.Instance

  defmodule RefusingZone do
    use GenServer

    def start_link({name, test}), do: GenServer.start_link(__MODULE__, test, name: name)

    @impl true
    def init(test), do: {:ok, test}

    @impl true
    def handle_call({:spec_admin, guid, action, stored_level, _claim}, _from, test) do
      send(test, {:spec_admin, guid, action, stored_level})
      {:reply, {:error, :storage_unavailable}, test}
    end
  end

  setup do
    {account, character} = account_with_character()
    {:ok, character} = Characters.admin_set_level(character, 23)
    connection = self()
    :ok = WorldManager.register_session(account.id, character.id, character.name, connection)

    on_exit(fn -> WorldManager.unregister_session(account.id, connection) end)

    %{
      account_id: account.id,
      character: character,
      guid: EntityId.player(character.id),
      zone_id: System.unique_integer([:positive])
    }
  end

  test "a registered character still entering its zone is not edited offline", %{character: character} do
    assert {:error, :zone_unavailable} == Portal.ability_command(character.id, {:bonus, 3, 4})
  end

  test "an online zone's error is returned without retrying offline", %{
    account_id: account_id,
    character: character,
    guid: guid,
    zone_id: zone_id
  } do
    start_supervised!({RefusingZone, {Instance.via_tuple(zone_id, 1), self()}})
    :ok = WorldManager.set_entity_guid(account_id, guid)
    :ok = WorldManager.update_session_zone(account_id, zone_id, 1)

    assert {:error, :storage_unavailable} == Portal.ability_command(character.id, {:bonus, 3, 4})
    assert_received {:spec_admin, ^guid, {:bonus, 3, 4}, 23}
  end

  test "a zone that disappeared is not treated as an offline character", %{
    account_id: account_id,
    character: character,
    guid: guid,
    zone_id: zone_id
  } do
    :ok = WorldManager.set_entity_guid(account_id, guid)
    :ok = WorldManager.update_session_zone(account_id, zone_id, 1)
    assert {:error, :zone_unavailable} == Portal.ability_command(character.id, {:bonus, 3, 4})
  end
end
