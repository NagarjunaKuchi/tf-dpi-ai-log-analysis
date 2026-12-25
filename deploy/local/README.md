# One-click local test stack (Windows)

Starts everything needed to try the service on one machine, **except PostgreSQL + pgvector, which you run yourself**.
For testing only.

## Before the first start
1. [Docker Desktop](https://www.docker.com/products/docker-desktop/), with about 10 GB of memory for Docker (6-7 GB for the smaller model) and
   about 25 GB of free disk space (both approximate).
2. Your PostgreSQL (16 or newer) with the pgvector extension, running and reachable from this machine. Use a user that may run
   `CREATE EXTENSION vector`, or create the extension first. If you do not have one yet:
   ```
   docker run -d --name pgvector -p 5432:5432 -e POSTGRES_PASSWORD=<password> -v pgvector:/var/lib/postgresql/data pgvector/pgvector:pg16
   ```

## Use
| Double-click (repository root) | What it does |
|---|---|
| `start-local.cmd` | Starts Docker Desktop if needed, checks the database, downloads the AI models, builds and starts the app. The first run asks for the database details and offers to create the database; later runs ask nothing. |
| `ask-local.cmd` | Asks a question about the logs and prints the report. The full JSON is saved in `deploy/local/reports`. |
| `stop-local.cmd` | Stops everything. Models and your database are kept. |

The app creates its tables in the database you name, so give it an empty one. After pulling new code, run `start-local.cmd` again to rebuild.

## What runs
| | Address | Notes |
|---|---|---|
| App | http://localhost:8080 (health and metrics: 8081) | Built from this checkout |
| Keycloak | http://localhost:8180 | User `tester` has all roles; its password is in `deploy/local/.env` |
| Ollama | internal | `llama3.1:8b`, or `llama3.2:3b` when Docker has less than 12 GB; plus `bge-m3` |
| Elasticsearch | internal | Made-up MOSIP-style errors from `sample-logs.txt`, reloaded with fresh timestamps when older than 2 hours |

## Settings
`deploy/local/.env` is written on the first run and is not committed. In it you can point the app at your own Elasticsearch (read-only),
change the model or the ports, and turn on an NVIDIA graphics card (`DPI_GPU=true`). Run `start-local.cmd` again afterwards.
Delete the file to be asked for the database again. With your own Elasticsearch, only WARN and higher logs from the last 24 hours are read at first.

Without a graphics card one question can take many minutes; the limit here is 20 minutes (`DPI_AGENT_TIMEOUT`).

To remove the downloaded models and sample logs too: `docker compose -f deploy/local/docker-compose.yml down -v` (your database is not touched).
