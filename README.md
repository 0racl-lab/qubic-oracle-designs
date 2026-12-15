# Qubic oracle designs

Proposed oracle interfaces for [Qubic](https://qubic.org). Five are implemented as ready-to-review patches for both repositories an oracle needs, **qubic/core** and **qubic/oracle-machine**. They include HttpRead, a safe "curl" oracle, at phase 1. A [dev-kit add-on](devkit/) runs them on a local testnet, and a [qubic-cli patch](patches/qubic-cli) lets you query them.

> **Status:** independent work, not part of Qubic and not yet reviewed by the core or oracle team. Nothing here is live on the network.

| Oracle | In one line | Status | Fee |
|---|---|---|---|
| [**EvmCallRead**](designs/evm-call-read.md) | Read EVM contract state (`eth_call`) at a finalized block | **Implemented:** core interface 5 + `read_evm_call` service | 1,000 QU |
| [**UtxoTxRead**](designs/utxo-tx-read.md) | Read one output of a confirmed **Dogecoin**, Bitcoin or Litecoin transaction | **Implemented:** core interface 6 + `read_utxo_tx` service | 1,000 QU |
| [**ContentRead**](designs/content-read.md) | Read a file by its SHA-256 hash: size, byte range or one JSON field | **Implemented:** core interface 7 + `read_content` service | 60–690 QU |
| [**EvmTxRead**](designs/evm-tx-read.md) | When and by whom an EVM transaction happened: block, timestamp, sender, value, status | **Implemented:** core interface 8 + `read_evm_tx` service | 1,000 QU |
| [EvmLogRead block time](prs/evmlogread-block-time/) | Pull request: add block number and timestamp to Qubic's existing EvmLogRead reply | **Ready to open:** core + oracle-machine patches | unchanged |
| [**HttpRead**](designs/http-read.md) | Read one value from an approved public web API | **Implemented (phase 1):** core interface 9 + `read_http` service (ECB rates, ERA5 weather) | 200 QU |
| [**FeedRegistry**](designs/http-read.md#feeds-governed-by-a-registry-contract) | Web feeds voted in by shareholders and read through HttpRead | Contract sketch + 56 tests | Oracle fee + request fee + feed fee |

## How Qubic oracles work (what this builds on)

Two points from the oracle-machine developers shape every design here:

- **Quorum agreement, not truth.** The oracle machine has no concept of truth. Computors accept a reply when a quorum of their oracle machines produced the same bytes, which stops anyone manipulating the path between the source and the contract. If one source isn't reliable enough, the oracle machine can combine several: the Price oracle's `gate_mexc` source already averages gate.io and MEXC for QUBIC/USDT.
- **Contracts are the main users.** Oracles exist so contracts can actively query data from outside Qubic when their logic needs it. Queries sent by users are mainly for developers testing their work.

So each interface here says exactly what a quorum is agreeing on (a call result, a transaction, a transaction output, a file's bytes, a source's published value), and leaves judging that data to the contract.

## The implemented five

Each follows Qubic's existing EvmLogRead / `read_evm_log` pair exactly:

- **Interface conventions:** fixed-size query and reply, a `code` field, every other field zeroed on failure, time-varying failures marked retriable.
- **Service conventions:** stdlib-only Python, the same OM node framing, configuration by environment variable.
- **Safety:** multi-provider byte agreement, abstaining (committing nothing) on any disagreement or error.

**EvmCallRead** lets a contract read what something *is* on an EVM chain at a fixed, finalized block: a token balance, an NFT owner, a pool's reserves. EvmLogRead only proves that an event happened. The call is pinned to the block hash (EIP-1898), runs from the zero address with a fixed 10M gas cap, and returns a revert as a result rather than a failure.

**EvmTxRead** is EvmLogRead's sibling. EvmLogRead returns what a transaction emitted; EvmTxRead returns when and by whom: block number, block timestamp, sender, recipient, native value and status. With both, a contract can accept a plain ERC-20 transfer, including USDT, which has no signed-transfer support, only if it was made after an order was opened. A reverted transaction is a final answer (`status = 0`), not "not finalized".

**UtxoTxRead** lets a contract settle on a Dogecoin payment, and on Bitcoin and Litecoin payments too, since all three share a transaction format and node RPC. The answer comes only once the transaction is deep enough on every node the oracle machine uses (Dogecoin minimum 10 confirmations). Amounts are exact koinu, and scripts are returned raw.

**HttpRead** (phase 1) reads one value from an approved web API, never a raw URL. The two sources so far are ECB reference rates for a closed day (via Frankfurter) and ERA5 daily weather at least 14 days old (via Open-Meteo's archive). Numbers are scaled exactly from the response text. Each machine fetches twice and abstains unless both fetches agree.

**ContentRead** lets a contract keep only a file's SHA-256 on-chain and read the file when it needs to: its size, up to 512 bytes, or one JSON field. Files come through IPFS gateways, Arweave or mirrors, but only bytes that match the hash are ever used, so a lying gateway can't change an answer. JSON comes back in RFC 8785 canonical form, so every machine produces identical bytes.

## The plan for a curl-like oracle

Phase 1 is implemented (above); the [design note](designs/http-read.md) explains why a literal "fetch any URL" oracle can't work on Qubic (machines must agree byte for byte, and the web doesn't), and what can:

- **Reviewed adapters per source**, not raw URLs.
- **Answers pinned** to a past timestamp or a final published figure.
- **Sources combined inside the oracle machine** where one provider isn't enough, like Price's `gate_mexc`.
- **One field out**, scaled exactly.
- **Abstain on any doubt.**

It covers launch candidates (ECB reference rates via Frankfurter, Open-Meteo's weather archive), who decides which sources exist, and a phased roadmap. The last phase lets feeds be voted in through a FeedRegistry contract, while the fetching stays in reviewed oracle-machine code. It makes no claim to truth: a reply is what a quorum of oracle machines agreed the source said.

### FeedRegistry: a contract sketch

[`contracts/FeedRegistry.h`](contracts/FeedRegistry.h) is that registry written as a QPI contract, assuming HttpRead is live:

- **Validation on-chain.** `https` only, a DNS host name (no IP addresses, ports or `user@`), URL-safe paths, typed placeholders, zero padding so each definition has one hash.
- **Lifecycle.** Proposing a feed takes a 1 billion QU deposit. Feeds go live by standard shareholder yes/no vote, which refunds the deposit. Unvoted proposals expire after 4 epochs and their deposit is burned into the registry's execution-fee reserve. Feeds are retired by vote. Definitions never change.
- **The registry is the gateway.** Contracts call `RequestValue`; the registry checks the caller, the timestamp and every parameter, takes the fee and sends an HttpRead query for the `feedreg` source. Oracle machines only serve a `feedreg` query whose request the registry recorded with that query id, so nobody can skip the registry or its fee.
- **Fees.** A feed can charge per use and can be restricted to one contract. Part of each feed fee is burned into the registry's reserve, the proposer gets a share, shareholders get the rest, and the feed fee is refunded if the oracle doesn't answer.
- **Staying alive.** The registry pays for its own execution and for the oracle notifications from its execution-fee reserve, so it burns on normal use: a small request fee on every call (kept even when a request is refused, so refusals can't drain it) and a voted share of every feed fee.

It is a sketch for discussion, not a contract proposal. The [design note](designs/http-read.md#feeds-governed-by-a-registry-contract) lists what core has to agree first.

### What the patches contain

Each repository gets a series of four patches, applied in order: `0001` adds EvmCallRead and UtxoTxRead, `0002` adds ContentRead, `0003` adds EvmTxRead, `0004` adds HttpRead. A fifth repository, **qubic-cli**, gets one patch so `-queryoracle` can build ContentRead and HttpRead queries and decode their replies.

| | qubic/core ([`patches/qubic-core/`](patches/qubic-core)) | qubic/oracle-machine ([`patches/oracle-machine/`](patches/oracle-machine)) |
|---|---|---|
| Interface / service | `src/oracle_interfaces/EvmCallRead.h`, `UtxoTxRead.h`, `ContentRead.h`, `EvmTxRead.h`, `HttpRead.h` | `oracles/read_evm_call/`, `oracles/read_utxo_tx/`, `oracles/read_content/`, `oracles/read_evm_tx/`, `oracles/read_http/` |
| Registration | `oracle_core/oracle_interfaces_def.h` (indices 5–9), `Qubic.vcxproj` | `om_common` config (slots 5–9), `docker-compose.yml`, `example_env`, CMake install |
| Tests | 23 tests appended to `test/oracle_engine.cpp`, in the style of EvmLogRead's, including registration in core's `replyIsValidFunc` | `selftest.py` + mocks per service (29, 33, 45, 33 and 81 checks), `live_check.py` for real endpoints |
| Based on | `v1.316.0` (c0ee814, the latest release). Without the test file it also applies to core-lite `fbf25e3`, which aio-qubic-dev-kit pins. | `72192da` (current `main`); also applies to `d385397`, which aio-qubic-dev-kit pins |

The headers in [`oracle_interfaces/`](oracle_interfaces) are byte-for-byte the ones the core patch adds; `check/implementation.sh` fails if they drift.

## Checks

```sh
check/implementation.sh    # clones both upstream repos, applies the patches, runs all the tests
check/check.sh             # compiles all five headers against qubic/core, checks sizes and offsets
check/contract.sh          # FeedRegistry: type-check against qubic/core, 56 native tests, contract-verify
MUTATIONS=1 check/contract.sh   # ... plus the mutation check (133 deliberate bugs, each must fail a test)
check/evmlogread_pr.sh     # EvmLogRead block-time PR: core develop + oracle-machine main, tests and selftest
check/cli.sh               # qubic-cli + patch: CLI query string -> read_http / read_content -> CLI reply text
check/devkit.sh            # devkit/ on aio-qubic-dev-kit: install, registry, compose, OM node end to end, revert
```

`implementation.sh` does five things:

1. Clones qubic/core at `v1.316.0` and oracle-machine at `72192da`, and applies the patches.
2. Checks that the headers here match the patched core.
3. Runs contract-verify's oracle-interface rules on the new headers, if the tool is installed.
4. Builds and runs the 23 new core tests on Linux. Core's full suite is MSVC-only, but these tests only need QPI and the interface registry.
5. Runs all five services' selftests against their mock nodes and sources.

`contract.sh` type-checks the contract against core's real QPI headers. The tests themselves run against `contracts/test/mock_qpi.h`, a small simulation of QPI: balances, burns, dividends, shareholder voting with core's 2/3 quorum rule, the hash map, dates and the HttpRead oracle (queries, fees and callbacks). Building a contract inside core needs MSVC.

CI runs all six scripts (with the mutation check) plus the official [contract-verify](https://github.com/qubic/contract-verify) action on every push.

Last local run (contract-verify lines from an earlier run with the tool installed; HttpRead's header is checked by the CI action):

```
EvmCallRead: Oracle interface compliance check PASSED
UtxoTxRead: Oracle interface compliance check PASSED
ContentRead: Oracle interface compliance check PASSED
EvmTxRead: Oracle interface compliance check PASSED
[  PASSED  ] 23 tests.
-- read_evm_call: SELFTEST PASSED (0 failure(s))
-- read_utxo_tx (mock Dogecoin nodes): SELFTEST PASSED (0 failure(s))
-- read_content (mock gateways): SELFTEST PASSED (0 failure(s))
-- read_evm_tx: SELFTEST PASSED (0 failure(s))
-- read_http (mock web sources): SELFTEST PASSED (0 failure(s))
CLI ROUND TRIP PASSED (0 failure(s))
== devkit checks passed
```

**Not tested yet:**

- **Real endpoints and nodes.** The selftests use mocks. `live_check.py` in each service runs one real query against your own endpoints: Base or Ethereum RPCs for EvmCallRead and EvmTxRead, your own dogecoind for UtxoTxRead, public IPFS gateways for ContentRead, Frankfurter and Open-Meteo for HttpRead.
- **Core's full MSVC suite on Windows.**
- **A full network round trip with core-lite.** `check/devkit.sh` runs the real oracle-machine node with the services, but plays the core node itself. The [dev-kit add-on](devkit/) is set up for the full run, which needs about 32 GB of RAM.
- **The add-on's Docker image.** `devkit/docker/oracle-machine/Dockerfile` hasn't been built yet; the native build of the same sources has.

## How an oracle interface gets added to Qubic

Oracle interfaces don't go through a computor proposal or an IPO. Per core's [oracle guide](https://github.com/qubic/core/blob/main/doc/contracts_oracles.md), the steps are:

1. **Interface header** in `src/oracle_interfaces/`, registered in `src/oracle_core/oracle_interfaces_def.h`. That's the core patch.
2. **Reference service** in [oracle-machine](https://github.com/qubic/oracle-machine). That's the oracle-machine patch, which needs its core submodule to point at a core with the new interfaces.
3. **Pull requests** to both repositories, reviewed by core developers. The interface ships in a core release that computors choose to run.

## Repository layout

```
designs/              one design note per oracle: purpose, how it works, rules, limits, tests, open questions
oracle_interfaces/    the interface headers (drop-in format for qubic/core src/oracle_interfaces/)
patches/              git format-patch series for qubic/core, qubic/oracle-machine and qubic-cli (apply in order)
devkit/               add-on for aio-qubic-dev-kit: installer, Dockerfile, compose override, fake core node
prs/                  stand-alone pull requests to existing Qubic code, with patches and PR descriptions
contracts/            FeedRegistry.h (contract sketch); test/ holds its native tests, QPI mock and mutation list
check/                check.sh (headers vs core), implementation.sh (patches + all tests), contract.sh (FeedRegistry),
                      cli.sh (qubic-cli round trip), devkit.sh (dev-kit add-on end to end)
.github/workflows/    CI
```

## Contributing

Issues and pull requests are welcome, especially answers to the open questions at the end of each design note.

## Licence

[MIT](LICENSE). The patches modify qubic/core and qubic/oracle-machine; those changes are offered under each project's own licence when contributed upstream. This project is independent and not affiliated with or endorsed by Qubic.
