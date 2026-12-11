defmodule BezgelorWorld.Mail.ServiceTest do
  @moduledoc """
  The realm-wide mail process: the login inbox, pushes (never twice), timed
  delivery and the expiry sweep it runs.
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]
  import BezgelorWorld.MailFixtures

  alias BezgelorDb.Mail, as: Db
  alias BezgelorDb.Repo
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Mail
  alias BezgelorWorld.Mail.Service

  @moduletag :database
  @single 1

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    {:ok, sender: player("Sender"), receiver: player("Receiver")}
  end

  # {new_mail?, [mail id]} of a ServerMailAvailable payload (ids only: the
  # oracle checks the rest of the packet).
  defp available(payload) do
    r = PacketReader.new(payload)
    {:ok, new, r} = PacketReader.read_bits(r, 1)
    {:ok, count, r} = PacketReader.read_uint32(r)
    {:ok, ids, _} = read_first_ids(r, count)
    {new == 1, count, ids}
  end

  # Only the first mail's id is easy to read (variable-length strings follow).
  defp read_first_ids(_r, 0), do: {:ok, [], nil}

  defp read_first_ids(r, _count) do
    {:ok, id, r} = PacketReader.read_uint64(r)
    {:ok, [id], r}
  end

  defp inbox_packets do
    receive do
      {:"$gen_cast", {:send_packet, :server_mail_available, payload}} ->
        [available(payload) | inbox_packets()]
    after
      50 -> []
    end
  end

  defp seed(from, to, extra \\ []) do
    {:ok, mail} =
      Mail.send_system(
        to.character.id,
        [subject: "From #{from.character.name}", message: "x"] ++ extra
      )

    mail
  end

  describe "login" do
    test "a fresh connection gets the whole inbox, unread mail sets NewMail", %{
      receiver: r,
      sender: s
    } do
      m1 = seed(s, r)
      m2 = seed(s, r, credits: 5)

      assert :ok = Service.login(r.character.id, self())
      assert [{true, 2, [id]}] = inbox_packets()
      assert id == m1.id
      assert MapSet.new([m1.id, m2.id]) == Service.known(r.character.id)
    end

    test "an empty inbox still gets the (empty) list", %{receiver: r} do
      Service.login(r.character.id, self())
      assert [{false, 0, []}] = inbox_packets()
    end

    test "read mail doesn't ring", %{receiver: r, sender: s} do
      m = seed(s, r)
      Db.mark_read(r.character.id, [m.id])
      Service.login(r.character.id, self())
      assert [{false, 1, [id]}] = inbox_packets()
      assert id == m.id
    end

    test "a teleport's re-entry on the same connection sends the inbox again, without the chime",
         %{receiver: r, sender: s} do
      m = seed(s, r)
      Service.login(r.character.id, self())
      assert [{true, 1, [_]}] = inbox_packets()
      # NexusForever MailManager.SendInitialPackets on every map add: ServerChangeWorld
      # resets the client's player data.
      Service.login(r.character.id, self())
      assert [{false, 1, [id]}] = inbox_packets()
      assert id == m.id
    end

    test "a relog (new connection) sends the inbox again, with attachments renumbered", %{
      receiver: r,
      sender: s
    } do
      mail = seed(s, r, items: [{@single, 1}, {@single, 1}, {@single, 1}])
      {:ok, _} = Db.claim_attachment(mail.id, 0)

      Service.login(r.character.id, self())
      assert [_] = inbox_packets()
      assert Enum.map(Db.get_mail(mail.id).attachments, & &1.index) == [0, 1]
      # a take closes the gap at once, as the client's list does
      {:ok, _} = Db.claim_attachment(mail.id, 0)
      Service.login(r.character.id, self())
      assert [{false, 1, _}] = inbox_packets()
      assert Enum.map(Db.get_mail(mail.id).attachments, & &1.index) == [0]
    end

    test "mail that is not delivered yet or has expired is not sent", %{receiver: r, sender: s} do
      seed(s, r, speed: :hour)
      seed(s, r, expires: {:days, -1})
      Service.login(r.character.id, self())
      assert [{false, 0, []}] = inbox_packets()
    end
  end

  describe "pushes" do
    test "reach an online player, once each", %{receiver: r, sender: s} do
      online(r)
      Service.login(r.character.id, self())
      inbox_packets()

      mail = seed(s, r)
      Service.sync()
      assert [{true, 1, [id]}] = inbox_packets()
      assert id == mail.id

      Service.push(r.character.id, [mail.id])
      Service.sync()
      assert inbox_packets() == []
    end

    test "to an offline player do nothing", %{receiver: r, sender: s} do
      seed(s, r)
      Service.sync()
      assert inbox_packets() == []
      assert Service.known(r.character.id) == nil
    end

    test "a push before the login completes isn't repeated by the login", %{
      receiver: r,
      sender: s
    } do
      online(r)
      mail = seed(s, r)
      Service.sync()
      assert [{true, 1, [id]}] = inbox_packets()
      assert id == mail.id

      other = seed(s, r)
      Service.login(r.character.id, self())
      # the second arrived by push; the login adds nothing the connection has had
      assert [{true, 1, [oid]}, {false, 0, []}] = inbox_packets()
      assert oid == other.id
    end

    test "opening a mailbox sends only what the connection hasn't had", %{receiver: r, sender: s} do
      online(r)
      Service.login(r.character.id, self())
      inbox_packets()

      # arrives while the player is online but the push is lost (e.g. a restart)
      {:ok, attrs_mail} =
        Db.insert_mail(
          %{
            recipient_id: r.character.id,
            sender_type: 0,
            sender_id: s.character.id,
            subject: "Missed",
            message: "m",
            create_time: DateTime.utc_now(),
            deliver_at: DateTime.utc_now()
          },
          []
        )

      Service.mailbox_opened(r.character.id)
      Service.sync()
      assert [{false, 1, [id]}] = inbox_packets()
      assert id == attrs_mail.id

      Service.mailbox_opened(r.character.id)
      Service.sync()
      assert inbox_packets() == []
    end

    test "unavailable tells the client and forgets the mail", %{receiver: r, sender: s} do
      online(r)
      Service.login(r.character.id, self())
      mail = seed(s, r)
      Service.sync()
      inbox_packets()

      Service.unavailable(r.character.id, [mail.id])
      Service.sync()
      assert_receive {:"$gen_cast", {:send_packet, :server_mail_unavailable, <<id::little-64>>}}
      assert id == mail.id
      refute MapSet.member?(Service.known(r.character.id), mail.id)
    end
  end

  describe "timed delivery" do
    test "an hour mail reaches an online player when its time comes", %{receiver: r, sender: s} do
      online(r)
      Service.login(r.character.id, self())
      inbox_packets()

      mail = seed(s, r, speed: :hour)
      Service.sync()
      assert inbox_packets() == []

      Service.tick(DateTime.add(DateTime.utc_now(), 3601, :second))
      assert [{true, 1, [id]}] = inbox_packets()
      assert id == mail.id
    end
  end

  describe "expiry" do
    test "the sweep deletes expired empty mail, returns a player's mail with contents", %{
      receiver: r,
      sender: s
    } do
      online(r)
      online(s)
      Service.login(r.character.id, self())
      inbox_packets()

      # a player's mail with credits (returnable), and an empty system mail
      Mail.send_mail(ctx(s), %{
        name: r.character.name,
        realm: "",
        subject: "Gift",
        message: "m",
        credits: 300,
        cash_on_delivery: 0,
        delivery_speed: 0,
        mailbox_unit_id: 1,
        item_guids: []
      })

      gift = Enum.find(Db.list_inbox(r.character.id), &(&1.subject == "Gift"))
      plain = seed(s, r)
      Service.sync()
      inbox_packets()

      past = DateTime.add(DateTime.utc_now(), -5, :second)

      Repo.update_all(from(m in BezgelorDb.Schema.Mail, where: m.id in ^[gift.id, plain.id]),
        set: [expires_at: past]
      )

      Service.tick()
      Service.sync()

      # the receiver loses both ...
      ids =
        for _ <- 1..2 do
          assert_receive {:"$gen_cast",
                          {:send_packet, :server_mail_unavailable, <<id::little-64>>}}

          id
        end

      assert Enum.sort(ids) == Enum.sort([gift.id, plain.id])
      assert Db.get_mail(plain.id) == nil
      # ... the gift goes back to the sender
      returned = Db.get_mail(gift.id)
      assert returned.recipient_id == s.character.id
      assert returned.subject == "Expired: Gift"
      assert returned.currency_amount == 300
      assert DateTime.diff(returned.expires_at, DateTime.utc_now()) > 29 * 86_400
      assert [{true, 1, [id]}] = inbox_packets()
      assert id == gift.id
    end
  end

  describe "rate limit" do
    test "ten sends a minute, per character", %{receiver: r, sender: s} do
      assert Enum.all?(1..10, fn _ -> Service.allow_send?(s.character.id) end)
      refute Service.allow_send?(s.character.id)
      assert Service.allow_send?(r.character.id)
    end
  end
end
