defmodule BezgelorWorld.VendorCharacterSelectTest do
  @moduledoc """
  The buyback list across a character select on one connection (`BezgelorWorld.Vendor`,
  `BezgelorProtocol.Handler.CharacterSelectHandler`). The client starts every entry from
  character select with an empty buyback list, so the server's list starts empty too: a
  ServerBuybackItemRemoved for a sale the client no longer lists drops the player, and the
  next character must not see or buy back the last one's sales. The test process is the
  player's connection, where the handlers keep the vendor session.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Handler.CharacterSelectHandler

  alias BezgelorProtocol.Packets.World.{
    ServerBuybackItems,
    ServerBuybackItemUpdated,
    ServerVendorItemsUpdated
  }

  alias BezgelorWorld.Handler.NpcHandler
  alias BezgelorWorld.{Inventory, Vendor}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  # A small real world without creature spawns.
  @world 625
  # Supply Officer Mazzu (NexusForever world DB entity 263029) and the first item he offers.
  @mazzu 24491
  @item 13179

  setup do
    {:ok, account} =
      Accounts.create_account(
        "buyback#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "BuybackRealm",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    [a, b] =
      for tag <- ["A", "B"] do
        {:ok, character} =
          Characters.create_character(account.id, %{
            realm_id: realm.id,
            name: "Seller#{tag}#{System.unique_integer([:positive])}",
            sex: 0,
            race: 1,
            class: 1,
            faction_id: 167,
            world_id: @world,
            world_zone_id: 0,
            location_x: 10.0,
            location_y: 20.0,
            location_z: 30.0
          })

        character
      end

    on_exit(fn -> InstanceSupervisor.stop_instance(@world, 1) end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:ok, a: a, b: b, state: state}
  end

  defp select(state, character) do
    assert {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
             CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    state
  end

  # A sale to Mazzu, as the vendor handlers make it (the inventory model is not saved here).
  defp sell_one(guid \\ 77) do
    {:ok, _} = Vendor.open(@mazzu, guid)

    model =
      Inventory.new(1, [
        %{
          id: 5,
          item_id: @item,
          container_type: :bag,
          slot: 2,
          quantity: 1,
          max_stack: 1,
          durability: 100,
          bound: false
        }
      ])

    {:ok, _model, _, _} = Vendor.sell(model, %{location: 1, bag_index: 2}, 1)
  end

  defp reopen(guid) do
    :ok = NpcHandler.handle_vendor(self(), guid, {@world, 1})

    # Take the sends in order. Matching each packet type in the receive would skip over a reversal.
    assert_received {:send_packet, stock}
    assert_received {:send_packet, list}
    refute_received {:send_packet, _}
    assert %ServerVendorItemsUpdated{guid: ^guid} = stock
    assert %ServerBuybackItems{} = list
    {:ok, writer} = ServerBuybackItems.write(list, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  test "reopening sends stock then the whole buyback list even after the last sale expires", %{
    a: a,
    state: state
  } do
    select(state, a)
    {:ok, _} = InstanceSupervisor.start_instance(@world, 1)
    {:ok, guid} = Instance.spawn_creature({@world, 1}, 1, {10.0, 20.0, 30.0})
    :ok = Instance.update_creature({@world, 1}, guid, &put_in(&1.entity.creature_id, @mazzu))

    {:ok, _, _, [update]} = sell_one(guid)
    {:ok, writer} = ServerBuybackItemUpdated.write(update, PacketWriter.new())
    row = PacketWriter.to_binary(writer)
    assert <<1::little-32, ^row::binary>> = reopen(guid)

    # Same character and vendor, with only the age of the sale changed.
    session = Vendor.session()
    [sale] = session.buyback
    Vendor.restore_session(%{session | buyback: [%{sale | sold_at: sale.sold_at - 1_800_000}]})
    assert <<0::little-32>> = reopen(guid)
    assert Vendor.session().buyback == []
  end

  test "the next character on the connection starts with an empty buyback list", %{
    a: a,
    b: b,
    state: state
  } do
    state = select(state, a)
    sell_one()
    assert [%{item_id: @item}] = Vendor.session().buyback

    # Back to character select, then character B: A's sale is neither listed nor bought back.
    _state = select(state, b)
    assert Vendor.session().buyback == []
    assert Vendor.selected_unit() == nil
    assert %ServerBuybackItems{items: []} = Vendor.buyback_list()
    assert {:ignore, _} = Vendor.buyback(Inventory.new(1, []), %{1 => 1_000}, 1)
  end

  test "the same character entering again starts empty too, as its client does", %{
    a: a,
    state: state
  } do
    state = select(state, a)
    sell_one()

    # Thirty minutes later the sale would expire; with the list kept, a vendor open or a sale
    # would send its removal to a client that never had it.
    _state = select(state, a)
    later = System.monotonic_time(:millisecond) + 1_800_000
    assert Vendor.expire_buyback(later) == []
    assert %ServerBuybackItems{items: []} = Vendor.buyback_list(later)
  end
end
