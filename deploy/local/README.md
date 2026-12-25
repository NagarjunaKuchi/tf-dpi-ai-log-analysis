# One-click local test stack (Windows)

Starts everything needed to try the service on one machine, **except PostgreSQL + pgvector, which you run yourself**.
For testing only.

## Before the first start
1. [Docker Desktop](https://www.docker.com/products/docker-desktop/), with about 11 GB of memory for Docker and about 25 GB of free disk space (both approximate).
   Docker often gets only half of the machine's memory; `start-local.cmd` warns when it is too little and says how to raise it.
2. Your PostgreSQL (16 or newer) with the pgvector extension, running and reachable from this machine. Use a user that may run
   `CREATE EXTENSION vector`, or create the extension first. If you do not have one yet:
   ```
   docker run -d --name pgvector -p 5432:5432 -e POSTGRES_PASSWORD=<password> -v pgvector:/var/lib/postgresql/data pgvector/pgvector:pg16
   ```

## Use
| Double-click (repository root) | What it does |
|---|---|
| `start-local.cmd` | Starts Docker Desktop if needed, checks the database, downloads the AI models, builds and starts the app. The first run asks for the database details and offers to create the database; later runs ask nothing. |
| `debug-local.cmd` | Same as `start-local.cmd`, but a debugger can attach (see below). |
| `ask-local.cmd` | Asks a question about the logs and prints the report. The full JSON is saved in `deploy/local/reports`. |
| `stop-local.cmd` | Stops everything. Models and your database are kept. |

The app creates its tables in the database you name, so give it an empty one. After pulling new code, run `start-local.cmd` again to rebuild.

## What runs
| | Address | Notes |
|---|---|---|
| App | http://localhost:8080 (health and metrics: 8081) | Built from this checkout |
| Keycloak | http://localhost:8180 | User `tester` has all roles; its password is in `deploy/local/.env` |
| Ollama | internal | `llama3.1:8b` for answers, `bge-m3` for search |
| Elasticsearch | internal | Made-up MOSIP-style errors from `sample-logs.txt`, reloaded with fresh timestamps when older than 2 hours |

## Debug with Eclipse
1. Once: *File > Import > Maven > Existing Maven Projects*, choose the repository root. Eclipse needs a Java 21 JDK for the project.
2. Double-click `debug-local.cmd` and wait for *Ready*.
3. In Eclipse, *Run > Debug Configurations > Remote Java Application > eclipse-debug > Debug*. If it is not listed, create a new
   *Remote Java Application* with project `dpi-agentic-rag-log-analysis`, host `127.0.0.1` and port `5005`.
4. Set a breakpoint, for example in `AnalysisController.submit`, and ask a question with `ask-local.cmd`.

Keep the source in Eclipse the same as the code that was started: after bigger changes run `debug-local.cmd` again and attach again.
Changes inside a method are usually applied to the running app when you save. An analysis that takes more
than 20 minutes, pauses included, ends as timed out (`DPI_AGENT_TIMEOUT`).
Other IDEs attach the same way. `start-local.cmd` closes the debug port again.

## Settings
`deploy/local/.env` is written on the first run and is not committed. In it you can point the app at your own Elasticsearch (read-only),
change the model or the ports (for the debug port, change it in Eclipse too), and turn on an NVIDIA graphics card (`DPI_GPU=true`). Run `start-local.cmd` again afterwards.
Delete the file to be asked for the database again. With your own Elasticsearch, only WARN and higher logs from the last 24 hours are read at first.

Without a graphics card one question took 3 to 6 minutes on a 4-core test machine; the limit here is 20 minutes (`DPI_AGENT_TIMEOUT`).
The smaller `llama3.2:3b` failed the one question it was tried on, because its output was not valid for the service.

To remove the downloaded models and sample logs too: `docker compose -f deploy/local/docker-compose.yml down -v` (your database is not touched).
