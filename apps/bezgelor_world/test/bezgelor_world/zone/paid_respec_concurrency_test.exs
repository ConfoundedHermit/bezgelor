defmodule BezgelorWorld.Zone.PaidRespecConcurrencyTest do
  use ExUnit.Case, async: false

  import BezgelorDb.DataCase, only: [create_account: 1, create_character!: 2]

  alias BezgelorDb.{ActionSets, Inventory, Repo, Tradeskills}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Crafting.Salvage
  alias BezgelorWorld.Handler.VendorSellHandler
  alias BezgelorWorld.{TestHelpers, Vendor}
  alias Ecto.Adapters.SQL.Sandbox

  @moduletag :database
  @gold 10_000
  @price 150
  @wait 10_000
  @sale_item 13_179
  @sale_proceeds 78
  @last_rucksack 80_884
  @rucksack_proceeds 25 * 50 * 50

  setup do
    # Shared sandbox ownership would put both actors on one connection.
    :ok = Sandbox.checkout(Repo, sandbox: false)
    account = create_account("respec")

    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn -> Repo.delete!(account) end)
    end)

    character = create_character!(account.id, %{level: 50})
    assert {:ok, %{gold: @gold}} = Inventory.modify_currency(character.id, :gold, @gold)
    before = %{ActionSets.new_state() | sets: %{0 => %{ActionSets.empty_set() | amps: [23]}}}
    :ok = ActionSets.save(character.id, before)
    after_ = put_in(before.sets[0].amps, [])
    %{character: character, build: after_}
  end

  test "a vendor sale started before a paid respec commits preserves both credit deltas",
       %{character: %{id: id}, build: build} do
    item = put_in_backpack(id, @sale_item)
    test = self()

    {respec, respec_pid} =
      worker(fn ->
        Repo.transaction(fn ->
          assert ActionSets.save_with_charge(id, build, @price) == {:ok, @gold - @price}
          send(test, :respec_has_wallet)
          await_release()
        end)
      end)

    assert_receive :respec_has_wallet, @wait

    {sale, sale_pid} =
      worker(fn ->
        # Armorer Thaako has the default 1.0 sell multiplier.
        assert {:ok, _packet} = Vendor.open(21_264, 88)
        VendorSellHandler.handle(sale_packet(item.slot), %{session_data: %{character_id: id}})
      end)

    # The old sale had already read the pre-debit balance when its UPDATE
    # blocked here. Only release the respec once PostgreSQL sees the wait.
    wait_for_lock(sale_pid, respec_pid)
    send(respec.pid, :release_transaction)

    assert {:ok, :ok} = Task.await(respec, @wait)
    assert {:reply_multi_world_encrypted, packets, _} = Task.await(sale, @wait)
    assert List.keymember?(packets, :server_combat_reward, 0)
    assert Repo.get(InventoryItem, item.id) == nil
    assert ActionSets.load(id) == build
    assert Inventory.get_currency(id, :gold) == @gold - @price + @sale_proceeds
  end

  test "a paid respec waits for a rucksack's character lock before taking the wallet",
       %{character: %{id: id} = character, build: build} do
    item = put_in_backpack(id, @last_rucksack)
    test = self()

    {rucksack, rucksack_pid} =
      worker(fn ->
        Repo.transaction(fn ->
          # Pause the real salvage call immediately after taking its first
          # lock. The nested call uses this same transaction and lock.
          Tradeskills.lock_character!(id)
          send(test, :rucksack_has_character)
          await_release()
          Salvage.salvage(character, item.id)
        end)
      end)

    assert_receive :rucksack_has_character, @wait
    {respec, respec_pid} = worker(fn -> ActionSets.save_with_charge(id, build, @price) end)

    # If the respec already took the wallet, resuming salvage now forms a
    # lock cycle. Character-before-wallet lets both transactions complete.
    wait_for_lock(respec_pid, rucksack_pid)
    send(rucksack.pid, :release_transaction)

    assert {:ok, {:ok, packets, []}} = Task.await(rucksack, @wait)
    assert Enum.any?(packets, &match?(%BezgelorProtocol.Packets.World.ServerCombatReward{}, &1))
    assert Task.await(respec, @wait) == {:ok, @gold + @rucksack_proceeds - @price}
    assert Repo.get(InventoryItem, item.id) == nil
    assert ActionSets.load(id) == build
    assert Inventory.get_currency(id, :gold) == @gold + @rucksack_proceeds - @price
  end

  defp put_in_backpack(id, item_id) do
    %InventoryItem{character_id: id, item_id: item_id, slot: 0}
    |> Repo.insert!()
  end

  defp sale_packet(slot) do
    PacketWriter.new()
    |> PacketWriter.write_bits(1, 9)
    |> PacketWriter.write_uint32(slot)
    |> PacketWriter.write_uint32(1)
    |> PacketWriter.to_binary()
  end

  defp worker(fun) do
    test = self()

    task =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)
        %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()")
        send(test, {:backend, self(), backend})
        fun.()
      end)

    pid = task.pid
    assert_receive {:backend, ^pid, backend}, @wait
    {task, backend}
  end

  defp wait_for_lock(waiting, blocking) do
    assert waiting != blocking

    TestHelpers.wait_until(fn ->
      Repo.query!("SELECT $2::int = ANY(pg_blocking_pids($1::int))", [waiting, blocking]).rows ==
        [[true]]
    end, @wait)
  end

  defp await_release do
    receive do
      :release_transaction -> :ok
    after
      @wait -> flunk("transaction was not released")
    end
  end
end
