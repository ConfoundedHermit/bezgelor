# Contributing to Bezgelor

Thank you for helping. Bezgelor is a fan-made WildStar server, built on the work of the
[NexusForever](https://github.com/NexusForever/NexusForever) project. Bug reports, test results, memories of how
the original game behaved and code are all welcome.

## Report a bug

* **In the game:** type `/c bug` in chat and answer the questions, or use the client's own "Report a Bug"
  window. The report reaches the developers with some context about your character and what you were doing.
* **On GitHub:** open an [issue](https://github.com/jrimmer/bezgelor/issues) with what you did, what you
  expected and what happened. Say which character, zone or quest if you can.
* **On Discord:** the community talks there; the current invite is on the website's Community page.

## If you played WildStar

The most useful thing you can give us is what you remember or recorded: how a fight went, what a vendor sold,
how long a boss's ground circle lasted. A screenshot, a video timestamp or a patch note is enough to turn a
guess into something we can cite. [docs/community/ground-truth.md](docs/community/ground-truth.md) says what
we can use and how. [docs/community/wildstar-delta.md](docs/community/wildstar-delta.md) lists every place
where we are guessing.

## Set up and run the tests

The README's *Quick Start* and *Running the Server* sections explain how to run the servers. For the tests:

* The Elixir and Erlang versions are pinned in `mise.toml`; `mise install` and `eval "$(mise env -s bash)"`
  put them on your path. Then `mix deps.get`.
* PostgreSQL must be running on port 5433 for the tests that use the database (settings in the
  `POSTGRES_*` environment variables, see the README). Tests use their own database
  (`bezgelor_test`), never the development one. `mix test` creates and migrates it.
* Run one app with `cd apps/bezgelor_world && mix test`, one file with
  `mix test apps/bezgelor_core/test/spell_test.exs` from the repository root, or everything with
  `scripts/test_all.sh`. It prints a table per app and says which optional groups ran.
* Tests that use the database run whenever PostgreSQL answers; `REQUIRE_DATABASE=1 mix test` turns a missing
  database into an error, which is what CI should use.
* The client-oracle tests run the real WildStar client's own packet parser on our bytes. They need your own
  copy of the client and a reverse-engineering workspace, so they are skipped when those are not found
  (`scripts/test_all.sh --no-oracle` skips them on purpose). A change to a server packet should still be
  checked with them by someone who has the client.
* Tests that start a server listen on port `0` and read the port back; do not hard-code a port.

## Pull requests

One change per pull request, committed with your own name and an email address (a GitHub no-reply address is
fine), with its tests. When it is merged, you are added to [CONTRIBUTORS.md](CONTRIBUTORS.md).

### Show that the game did it

A change to what the game does needs evidence that WildStar did it. For each message, number and rule, say in the
description where it comes from:

* **The client** is the strongest source: a message's reader or handler, a table and row, an addon's Lua. A
  recording or a patch note counts too, with a link and a timestamp. Another emulator is a good lead, not proof.
* **For a message**, say what the client does when it receives it, or what the client writes bit by bit. Its name
  and its byte layout are not enough: a message can parse correctly and mean something else.
* **For a number or a rule of your own**, say that it is your choice, and record it as described below.
* **For a new data file**, say what produced it, add the script under `tools/`, and mark its provenance. Values
  copied from client tables stay out of the repository.
* **Say what you tested**, in the tests and in a real client.

"I could not check this" is a welcome thing to write. It tells us where to look.

## Conventions

* **Say how sure you are.** Generated data carries a `provenance` of `reference` (taken from a retail source),
  `derived` (computed from client data by a rule we wrote) or `guess`, and a `basis` that says why. The
  convention is in [docs/design/provenance.md](docs/design/provenance.md). Do not present a guess as fact.
* **Record chosen values.** A rate, range, timer, formula or default that is our choice rather than the
  client's or retail's goes in [docs/design/designed-values.md](docs/design/designed-values.md), with its basis
  and status.
* **Generated documents.** The pages under [docs/community](docs/community/README.md) are partly generated.
  Change the generator in `tools/` and regenerate (for example `python3 -I tools/provenance/report.py`); each
  generator has a `--check` mode that fails when its output is stale; run it before you commit.
* **Release notes.** A change a player or tester would notice has a `## Release note` section in its pull request
  description (`Section:`, `Group:`, `Text:`, optionally `Credit:`; `None` for a change players do not see): plain
  sentences for players, one line per change, no issue ids, commit hashes or code names. Pull requests do not edit
  the notes file; the release step builds the entry from the milestone with `tools/release_notes_from_prs.py`,
  then `python3 -I tools/release_notes.py` refreshes [docs/players/release-notes.md](docs/players/release-notes.md).
  The details are in [AGENTS.md](AGENTS.md).
* **Test reports are published.** Runs of the headless clients and the encounter simulator are synthetic (test
  characters on a test server). They go in [docs/community/test-reports](docs/community/test-reports/README.md)
  as JSON plus Markdown, with the command that reproduces them.
* **Be kind to the work we build on.** Describe differences from NexusForever neutrally and gratefully: "the
  client reads this as 6 bits, the model writes 32", not "this is wrong".

## How a release works

Each release has a public **milestone** (for example [1.2.2](https://github.com/jrimmer/bezgelor/milestones)) that
lists every pull request and issue planned for it, with a count of what is open and closed.

1. **Planning.** A pull request or issue that is accepted for the release gets its milestone. Anyone can follow
   the milestone to see what is shipping.
2. **Scope freeze.** After the freeze date, only fixes for what is already in the release are added. An accepted
   pull request that misses the freeze moves to the next milestone.
3. **Release branch.** Accepted pull requests merge into `release/<version>`. `main` holds what has shipped.
4. **Candidate.** A tag `v<version>-rc.1` on the release branch is built and put on Arboria PTR for testing. Each
   fix after that gets the next candidate tag. The draft pre-release for the version lists what the candidate holds.
5. **Release.** The branch merges to `main`, the tag `v<version>` is created, the GitHub release is published, and
   the version is switched in on Bezgelor.

Label a pull request `release:new`, `release:improved` or `release:fixed` so the generated release notes group it
(`skip-release-notes` leaves it out). The player-facing text is the `## Release note` section of the pull request;
the release step collects the sections of the milestone's merged pull requests into the notes file
(`tools/release_notes_from_prs.py`), so no pull request edits that file.

## Licence

The code is licensed under the [GNU Affero General Public License v3.0](LICENSE), and contributions are
accepted under the same licence. If you run a modified version of the server for other people, the licence
requires you to make your source available to them.
