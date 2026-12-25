# ThruFlow 2.0 local workspace

This is a single-user test service for the Mac preview. It binds only to
`127.0.0.1:8272` and uses the Python standard library. Run from the repo root.

```sh
python3 -B -m unittest discover -s server/workspace
python3 -B server/workspace/beta_server.py
```

The default directory is `~/Library/Application Support/ThruFlow-Beta-Server`.
The server creates a private `client-token` and a separate `workspace.sqlite`.
Provision a private copy of the token as `Beta200-client-token` inside the
beta app's Application Support directory. Never store credentials or database
copies in the repository. Select regular mode and restart the app.

`GET /health` reports availability. `GET /v2/workspace` requires bearer
authorization and returns a JSON document and a quoted revision in ETag.
The empty document has version 2 and arrays for areas, projects, tasks,
sessions, segments, breaks, activities and intervals. Dates use seconds since
2001-01-01 UTC. See `BetaWorkspaceDocument.swift` for row fields and UUID links.
`PUT /v2/workspace` requires the last ETag in If-Match. A successful write
advances the revision. A stale write returns 412. The size limit is 16 MiB.

The client loads on launch and sends changed documents after committed
edits. Identical documents consume no revision. Connection failures block
editing until retry. A conflict requires reopening the server version.
There is no live subscription, automatic merge or durable offline outbox.
Unsaved or unacknowledged edits can be lost on exit. A physical phone or
watch cannot use the Mac's loopback address. Do not expose this service
to the network or import a production database into it.
