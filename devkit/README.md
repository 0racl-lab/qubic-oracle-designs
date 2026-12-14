# Try the oracles on aio-qubic-dev-kit

[aio-qubic-dev-kit](https://github.com/double-k-3033/aio-qubic-dev-kit) runs a whole local Qubic testnet in Docker: core-lite with 676 computors, bob, an explorer and, optionally, an oracle machine. This folder adds the proposed oracles to it, so you can send real oracle queries on your own testnet:

- **ContentRead (7):** read a file by its SHA-256.
- **HttpRead (9):** read one value from an approved web API.

> **Status:** tested against the kit at `d3d900d` (core-lite `fbf25e3`, oracle-machine `d385397`) by [`check/devkit.sh`](../check/devkit.sh). That check runs the real oracle-machine node with both services, without core-lite. **The full testnet round trip with core-lite has not been run yet.** It needs a machine with about 32 GB of RAM.

## What you need

- **For the whole testnet:** about 24–32 GB of RAM, an AVX2 CPU, Docker with Compose, and 25–50 GB of disk a day. That's the kit's own requirement.
- **For the oracle machine on its own:** much less (see [Without the testnet](#without-the-testnet)).
- **Outbound HTTPS from the oracle machine** for live answers: IPFS and Arweave gateways, `api.frankfurter.dev` and `archive-api.open-meteo.com`.

## Install

```sh
git clone https://github.com/double-k-3033/aio-qubic-dev-kit && cd aio-qubic-dev-kit
git submodule update --init --recursive
/path/to/qubic-oracle-designs/devkit/install.sh .      # apply
./scripts/up.sh --oracle                               # build and start, core-lite included
```

`install.sh` changes these things in the kit:

| Where | What |
|---|---|
| `core-lite/` | the core patch series: interfaces 5–9 and their registration. Core's test file is left alone. |
| `oracle-machine/` | the oracle-machine patch series: the five services, and OM node slots 5–9 |
| `docker/oracle-machine/Dockerfile` | the image the kit's oracle profile builds from. **The kit's compose file refers to it, but the kit doesn't ship it**, so `up.sh --oracle` fails without it. Kept if you already have one. |
| `docker-compose.oracles.yml` | adds `oracle-content` and `oracle-http`, and points the OM node's slots 7 and 9 at them |
| `.env` | `COMPOSE_FILE=docker-compose.yml:docker-compose.oracles.yml`, so `up.sh` and plain `docker compose` use the override |

Other notes:
- Running it again changes nothing.
- `devkit/install.sh . --revert` undoes all of it.
- Changing core-lite means `up.sh` rebuilds it, which restarts the chain.

### Settings (kit `.env`)

| Variable | Default |
|---|---|
| `CONTENT_IPFS_GATEWAYS` | `https://ipfs.io,https://dweb.link` |
| `CONTENT_ARWEAVE_GATEWAYS` | `https://arweave.net` |
| `CONTENT_MIRRORS` | none (URL templates with `{sha256}`) |
| `HTTP_READ_FRANKFURTER_HOSTS` | `https://api.frankfurter.dev`. Add a second host (e.g. your own `lineofflight/frankfurter`) so the two fetches come from independent servers. |
| `HTTP_READ_OPENMETEO_ARCHIVE_HOSTS` | `https://archive-api.open-meteo.com` |
| `HTTP_READ_OPENMETEO_APIKEY` | empty. Open-Meteo's free API is non-commercial. |

## Send queries

The stock `qubic-cli -queryoracle` only knows Price and Mock. [`patches/qubic-cli`](../patches/qubic-cli) adds ContentRead and HttpRead. [`check/cli.sh`](../check/cli.sh) builds the patched CLI into `.cli/cli/build/qubic-cli`, with its core submodule patched too, and tests it.

```sh
Q=.cli/cli/build/qubic-cli
$Q -nodeip 127.0.0.1 -seed <a funded testnet seed> -queryoracle http \
   "frankfurter,1,2024-01-02,rate,decimal:6,EUR,USD"
$Q -nodeip 127.0.0.1 -seed <seed> -queryoracle http \
   "openmeteo_ar,1,2024-06-01,value,decimal:1,51.5074,-0.1278,precipitation_sum"
$Q -nodeip 127.0.0.1 -seed <seed> -queryoracle content \
   "<sha256 of your file>,ipfs:<cid>,json:meta.licence,4096"
$Q -nodeip 127.0.0.1 -getoraclequery user+ <tick>           # the query and its reply, decoded
```

Run `$Q -queryoracle http` or `$Q -queryoracle content` with no query string to see the format. Each query costs its fee: 200 QU for HttpRead, and 50 QU plus 10 QU per MiB of `maxFileSize` for ContentRead.

**Use testnet seeds only.** These are test oracles on a local chain.

## Without the testnet

You don't need core-lite to see the oracle machine work. [`test/fake_core_node.py`](test/fake_core_node.py) plays the core node's side of the core ↔ oracle-machine link. It sends one query frame to the OM node and prints the reply.

```sh
cd aio-qubic-dev-kit && docker compose build oracle-machine     # just the oracle image
docker compose --profile oracle up -d oracle-machine oracle-http oracle-content
# the OM node only accepts the IPs in QUBIC_NODES (core-lite's, 10.77.0.10): run the fake node from a
# container on qubicnet with that address, or set QUBIC_NODES to your own address for the test
python3 devkit/test/fake_core_node.py --om 10.77.0.20 http frankfurter 1 2024-01-02 rate decimal:6 EUR USD
```

`check/devkit.sh` does the same without Docker:
1. It builds the kit's patched `oracle_machine_node` natively.
2. It starts `read_http` and `read_content` against mock sources.
3. It sends HttpRead and ContentRead queries through the node and checks the replies.

## Renting the machine instead

If you don't have a machine with 32 GB of RAM, a short-lived cloud VM works: install, test, then destroy it. Don't put real API keys or mainnet seeds on a machine you don't control. The test oracles don't need either.
