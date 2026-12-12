defmodule BezgelorWorld.E2E.MailSessionTest do
  @moduledoc """
  Mail end to end with two headless clients (two accounts) next to the
  Northern Wilds mailbox: send with an item and credits, the push to the
  online recipient, take the credits and the item, cash on delivery, return,
  delete, and the inbox a returning client gets at login. Every packet either
  client receives is checked by the real client's parser (the oracle).
  """
  use ExUnit.Case, async: false

  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorDb.Mail, as: Db
  alias BezgelorDb.{Accounts, Characters, Realms, Repo}
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.TestClient

  @moduletag :database
  @moduletag timeout: 600_000

  # The mailbox of Northern Wilds (world 426) is at (4324.9, -751.5, -5674.7).
  @position {4320.0, -751.5, -5672.0}
  # Neither is bind-on-pickup in the client tables (Item2 bind_flags 0): mail refuses soulbound items.
  @stackable 1_889
  @sword 3_795
  # The Ammo Box binds on pickup (Item2 bind_flags 0x08): mail refuses it, MailCannotTransferItem (0x5B).
  @bind_on_pickup 12_886
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_mail_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_mail_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_mail_listener)}
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    {:ok, alpha: player("Alpha"), beta: player("Beta")}
  end

  defp player(prefix) do
    email = "e2e#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    suffix =
      System.unique_integer([:positive])
      |> Integer.to_string()
      |> String.to_charlist()
      |> Enum.map(&(&1 + 49))
      |> to_string()

    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: prefix <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 3,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

    {:ok, _} = DbInventory.modify_currency(character.id, :gold, 50_000)
    %{account: account, email: email, session_key: session_key, character: character}
  end

  defp enter(port, p) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle(@unchecked)
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    {client, _} = TestClient.collect(client, 500)
    client
  end

  # -- packets -----------------------------------------------------------------------

  defp mail_send(client, to, opts) do
    items = Keyword.get(opts, :items, [])
    items = items ++ List.duplicate(0, 10 - length(items))

    payload =
      PacketWriter.new()
      |> PacketWriter.write_wide_string(to)
      |> PacketWriter.write_wide_string("")
      |> PacketWriter.write_wide_string(Keyword.get(opts, :subject, "Hello"))
      |> PacketWriter.write_wide_string(Keyword.get(opts, :message, "Here is something for you"))
      |> PacketWriter.write_uint64(Keyword.get(opts, :credits, 0))
      |> PacketWriter.write_uint64(Keyword.get(opts, :cod, 0))
      |> PacketWriter.write_bits(0, 2)
      |> PacketWriter.write_uint32(Keyword.fetch!(opts, :unit))
      |> then(fn w -> Enum.reduce(items, w, &PacketWriter.write_uint64(&2, &1)) end)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_mail_send, payload)
  end

  defp ids_packet(client, opcode, ids, unit \\ nil) do
    w = PacketWriter.new() |> PacketWriter.write_uint32(length(ids))
    w = Enum.reduce(ids, w, &PacketWriter.write_uint64(&2, &1))
    w = if unit, do: PacketWriter.write_uint32(w, unit), else: w
    TestClient.send_packet(client, opcode, PacketWriter.to_binary(w))
  end

  defp mail_op(client, opcode, mail_id, unit, index \\ nil) do
    w = PacketWriter.new() |> PacketWriter.write_uint64(mail_id)
    w = if index, do: PacketWriter.write_uint32(w, index), else: w
    w = if unit, do: PacketWriter.write_uint32(w, unit), else: w
    TestClient.send_packet(client, opcode, PacketWriter.to_binary(w))
  end

  # ServerMailAvailable -> {new_mail?, [mail map]}
  defp decode_available(payload) do
    r = PacketReader.new(payload)
    {:ok, new, r} = PacketReader.read_bits(r, 1)
    {:ok, count, r} = PacketReader.read_uint32(r)
    {mails, _r} = Enum.map_reduce(List.duplicate(nil, count), r, fn _, r -> decode_mail(r) end)
    {new == 1, mails}
  end

  defp decode_mail(r) do
    {:ok, id, r} = PacketReader.read_uint64(r)
    {:ok, sender_type, r} = PacketReader.read_bits(r, 32)
    {:ok, _content, r} = PacketReader.read_bits(r, 14)
    {:ok, subject, r} = PacketReader.read_wide_string(r)
    {:ok, message, r} = PacketReader.read_wide_string(r)
    {:ok, _, r} = PacketReader.read_bits(r, 21)
    {:ok, _, r} = PacketReader.read_bits(r, 21)
    {:ok, creature, r} = PacketReader.read_bits(r, 18)
    {:ok, _, r} = PacketReader.read_bits(r, 4)
    {:ok, credits, r} = PacketReader.read_uint64(r)
    {:ok, cod, r} = PacketReader.read_uint64(r)
    {:ok, days, r} = PacketReader.read_float32(r)
    {:ok, flags, r} = PacketReader.read_bits(r, 32)
    {:ok, realm, r} = PacketReader.read_bits(r, 14)
    {:ok, sender, r} = PacketReader.read_uint64(r)
    {:ok, n, r} = PacketReader.read_uint32(r)

    {attachments, r} =
      Enum.map_reduce(List.duplicate(nil, n), r, fn _, r ->
        {:ok, item, r} = PacketReader.read_bits(r, 18)
        {:ok, stack, r} = PacketReader.read_uint32(r)
        {:ok, _charges, r} = PacketReader.read_uint32(r)
        {:ok, _, r} = PacketReader.read_uint64(r)
        {:ok, _, r} = PacketReader.read_uint32(r)
        {:ok, _, r} = PacketReader.read_uint64(r)
        {:ok, _, r} = PacketReader.read_bits(r, 18)
        {:ok, _, r} = PacketReader.read_bytes(r, 20 + 32)
        {{item, stack}, r}
      end)

    {%{
       id: id,
       sender_type: sender_type,
       subject: subject,
       message: message,
       creature: creature,
       credits: credits,
       cod: cod,
       days: days,
       flags: flags,
       sender: {realm, sender},
       attachments: attachments
     }, r}
  end

  # ServerMailResult -> {action, mail_id, result}
  defp result(<<action::little-32, id::little-64, result::8, _::bits>>), do: {action, id, result}
  # ServerMailTakeAttachment -> {mail_id, result, index}
  defp taken(<<id::little-64, result::8, index::little-32, _::bits>>), do: {id, result, index}

  defp mailbox_unit(position) do
    BezgelorWorld.CreatureManager.get_creatures_in_range(426, position, 30.0)
    |> Enum.find(&(&1.spawn_def[:entity_type] == 12))
    |> then(& &1.entity.guid)
  end

  defp total_credits(ps),
    do: Enum.sum(for p <- ps, do: DbInventory.get_currency(p.character.id, :gold))

  test "two players mail items, credits and a COD, and return and delete", ctx do
    alpha = ctx.alpha
    beta = ctx.beta
    {:ok, [herbs]} = DbInventory.add_item(alpha.character.id, @stackable, 4, %{max_stack: 6})
    {:ok, [sword]} = DbInventory.add_item(alpha.character.id, @sword, 1, %{max_stack: 1})
    {:ok, [wand]} = DbInventory.add_item(alpha.character.id, 3815, 1, %{max_stack: 1})
    {:ok, [ammo]} = DbInventory.add_item(alpha.character.id, @bind_on_pickup, 1, %{max_stack: 6})
    credits_at_start = total_credits([alpha, beta])

    a = enter(ctx.port, alpha)
    b = enter(ctx.port, beta)

    # The mailbox is in the zone, as the entity type the client expects.
    unit = mailbox_unit(@position)
    assert unit, "no mailbox near the test position"

    # Both got their (empty) inbox at login.
    {_, payload} = TestClient.expect(b, :server_mail_available)
    assert {false, []} = decode_available(payload)
    a = TestClient.clear(a)
    b = TestClient.clear(b)

    # 0. Bind-on-pickup gear is refused: the client hears why, and the item stays in the bags.
    a = mail_send(a, beta.character.name, unit: unit, items: [ammo.id])
    {a, refused} = TestClient.expect(a, :server_mail_result)
    assert {1, _, 0x5B} = result(refused)
    assert Enum.any?(DbInventory.get_items(alpha.character.id, :bag), &(&1.id == ammo.id))
    a = TestClient.clear(a)

    # 1. Alpha mails Beta herbs and a sword with 2 000 credits.
    a = mail_send(a, beta.character.name, unit: unit, credits: 2_000, items: [herbs.id, sword.id])
    {a, delete1} = TestClient.expect(a, :server_item_delete)
    assert <<guid::little-64, _::bits>> = delete1
    assert guid in [herbs.id, sword.id]
    {a, _} = TestClient.expect(a, :server_combat_reward)
    {a, sent} = TestClient.expect(a, :server_mail_result)
    assert {1, 0, 0} = result(sent)

    {b, pushed} = TestClient.expect(b, :server_mail_available)
    assert {true, [mail]} = decode_available(pushed)
    assert mail.subject == "Hello"
    assert mail.message == "Here is something for you"
    assert mail.sender == {1, alpha.character.id}
    assert mail.sender_type == 0
    assert mail.credits == 2_000
    assert mail.cod == 0
    assert mail.attachments == [{@stackable, 4}, {@sword, 1}]
    assert mail.days > 29.9 and mail.days <= 30.0

    # the sender's name is asked for by identity
    ask =
      PacketWriter.new()
      |> PacketWriter.write_bits(0, 4)
      |> PacketWriter.write_bits(1, 14)
      |> PacketWriter.write_uint64(alpha.character.id)
      |> PacketWriter.to_binary()

    b = TestClient.send_packet(b, :client_player_info_request, ask)
    {b, info} = TestClient.expect(b, :server_player_info_basic_response)
    assert {0, 1, id} = player_info(info)
    assert id == alpha.character.id

    # 2. Beta reads it, takes the credits and both items.
    b = ids_packet(b, :client_mail_open, [mail.id])
    b = mail_op(b, :client_mail_take_cash, mail.id, unit)
    {b, reward} = TestClient.expect(b, :server_combat_reward)
    # Credits (CurrencyType 1 - 1 = stat 0), 50 000 + the 2 000 sent
    assert {0, 52_000} = combat_reward(reward)
    {b, cash} = TestClient.expect(b, :server_mail_result)
    assert {2, id, 0} = result(cash)
    assert id == mail.id

    b = mail_op(b, :client_mail_take_attachment, mail.id, unit, 0)
    {b, _add} = TestClient.expect(b, :server_item_add)
    {b, took} = TestClient.expect(b, :server_mail_take_attachment)
    assert {id, 0, 0} = taken(took)
    assert id == mail.id

    # the client's list closes the gap, so the second item is at place 0 now (#1738)
    b = mail_op(b, :client_mail_take_attachment, mail.id, unit, 0)
    {b, _add} = TestClient.expect(b, :server_item_add)
    {b, took} = TestClient.expect(b, :server_mail_take_attachment)
    assert {_, 0, 0} = taken(took)

    # nothing is left to take
    b = mail_op(b, :client_mail_take_attachment, mail.id, unit, 0)
    {b, again} = TestClient.expect(b, :server_mail_take_attachment)
    assert {_, 0x42, 0} = taken(again)

    assert [%{item_id: @stackable, quantity: 4}, %{item_id: @sword}] =
             DbInventory.get_items(beta.character.id, :bag) |> Enum.sort_by(& &1.slot)

    # (the refused Ammo Box is still there)
    assert DbInventory.get_items(alpha.character.id, :bag)
           |> Enum.map(& &1.item_id)
           |> Enum.sort() == [3815, @bind_on_pickup]

    # Beta may now delete the empty mail.
    b = ids_packet(b, :client_mail_delete, [mail.id])
    {b, unavailable} = TestClient.expect(b, :server_mail_unavailable)
    assert <<id::little-64>> = unavailable
    assert id == mail.id
    {b, deleted} = TestClient.expect(b, :server_mail_result)
    assert {5, _, 0} = result(deleted)

    # 3. Cash on delivery: Alpha sells Beta the wand for 1 500.
    a = TestClient.clear(a)

    a =
      mail_send(a, beta.character.name, unit: unit, cod: 1_500, items: [wand.id], subject: "Wand")

    {a, _} = TestClient.expect(a, :server_mail_result)
    {b, cod_push} = TestClient.expect(b, :server_mail_available)
    assert {true, [cod_mail]} = decode_available(cod_push)
    assert cod_mail.cod == 1_500
    assert cod_mail.credits == 0

    b = mail_op(b, :client_mail_take_attachment, cod_mail.id, unit, 0)
    {b, refused} = TestClient.expect(b, :server_mail_take_attachment)
    # Mail_InsufficientFunds: pay first
    assert {_, 0x43, 0} = taken(refused)

    b = mail_op(b, :client_mail_pay_cod, cod_mail.id, unit)
    {b, _} = TestClient.expect(b, :server_combat_reward)
    {b, paid} = TestClient.expect(b, :server_mail_result)
    assert {3, _, 0} = result(paid)

    {a, cash_mail} = TestClient.expect(a, :server_mail_available)
    assert {true, [proceeds]} = decode_available(cash_mail)
    assert proceeds.credits == 1_500
    assert proceeds.subject == "Cash from: Wand"
    assert proceeds.sender == {1, beta.character.id}

    b = mail_op(b, :client_mail_take_attachment, cod_mail.id, unit, 0)
    {b, _} = TestClient.expect(b, :server_item_add)
    {b, _} = TestClient.expect(b, :server_mail_take_attachment)

    a = mail_op(a, :client_mail_take_cash, proceeds.id, unit)
    {a, _} = TestClient.expect(a, :server_combat_reward)
    {a, _} = TestClient.expect(a, :server_mail_result)

    # 4. Return: Alpha mails 700 credits, Beta sends it back.
    a = mail_send(a, beta.character.name, unit: unit, credits: 700, subject: "Gift")
    {a, _} = TestClient.expect(a, :server_combat_reward)
    {a, _} = TestClient.expect(a, :server_mail_result)
    {b, gift_push} = TestClient.expect(b, :server_mail_available)
    assert {true, [gift]} = decode_available(gift_push)

    b = mail_op(b, :client_mail_return, gift.id, nil)
    {b, gone} = TestClient.expect(b, :server_mail_unavailable)
    assert <<gift_id::little-64>> = gone
    assert gift_id == gift.id
    {b, returned_ok} = TestClient.expect(b, :server_mail_result)
    assert {1, ^gift_id, 0} = result(returned_ok)

    {a, back_push} = TestClient.expect(a, :server_mail_available)
    assert {true, [back]} = decode_available(back_push)
    assert back.id == gift.id
    assert back.subject == "Returned: Gift"
    assert back.credits == 700
    assert back.sender == {1, beta.character.id}

    # 5. Far from a mailbox nothing can be taken.
    a = mail_op(a, :client_mail_take_cash, back.id, 12_345)
    {a, far} = TestClient.expect(a, :server_mail_result)
    assert {2, _, 0x41} = result(far)

    # Conservation: credits only left the game as postage.
    total_after = total_credits([alpha, beta])
    assert total_after < credits_at_start
    assert credits_at_start - total_after > 2_000
    assert credits_at_start - total_after < 5_000, "only postage should be lost"

    # 6. Beta logs out and back in: the inbox the server still holds arrives at login.
    remaining = Db.list_inbox(beta.character.id) |> Enum.map(& &1.id)
    TestClient.close(b)
    Process.sleep(500)
    b2 = enter(ctx.port, beta)
    {_, relogin} = TestClient.expect(b2, :server_mail_available)
    {_, relogin_mails} = decode_available(relogin)
    assert Enum.map(relogin_mails, & &1.id) == remaining

    TestClient.close(a)
    TestClient.close(b2)
  end

  defp combat_reward(payload) do
    r = PacketReader.new(payload)
    {:ok, stat, r} = PacketReader.read_bits(r, 5)
    {:ok, value, _} = PacketReader.read_uint64(r)
    {stat, value}
  end

  defp player_info(payload) do
    r = PacketReader.new(payload)
    {:ok, code, r} = PacketReader.read_bits(r, 3)
    {:ok, realm, r} = PacketReader.read_bits(r, 14)
    {:ok, id, _} = PacketReader.read_uint64(r)
    {code, realm, id}
  end
end
