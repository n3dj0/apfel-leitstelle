# Apfel Leitstelle

A native SwiftUI dashboard for services on an Apple Silicon Mac running macOS 14 or later. The overview combines host CPU, unified memory, and storage with a persistent service watchlist.

![System overview showing host resource usage and a watchlist with status, ports, CPU, and memory for each service.](docs/screenshots/overview.png)

*Example watchlist on a Mac mini, with sample readings for Jellyfin, Transmission, Syncthing, and LM Studio.*

## Run the app

Open **Apfel Leitstelle.app** from the release archive, or build a local copy from the project directory with the Xcode command-line tools installed.

```sh
./build.sh
open "dist/Apfel Leitstelle.app"
```

The build produces an arm64-only, ad-hoc signed application. The release archive includes the complete Swift package. Open `Package.swift` in Xcode to edit it. Run `swift test` on an Apple Silicon Mac to execute the tests.

## Add a service

1. Choose **Add Service** or press **⌘N**.
2. Search by name, executable path, image, or port. The **Apps**, **Background**, and **Containers** filters narrow the list.
3. Select an item and choose **Add Service**. The dashboard starts collecting its available metrics.
4. Click its row to inspect port bindings, PIDs or image, CPU, memory, uptime or container status, and a detected web address. **Configure** lets you rename the entry and override its web address, including a custom scheme, port, or path.

<img src="docs/screenshots/transmission-details.png" width="620" alt="Transmission container details showing resource usage, runtime status, web address, and TCP and UDP port bindings.">

*In this example, Transmission’s web interface is available on Mac port `19091`, which Docker maps to port `9091` inside the container.*

The sidebar controls the refresh interval. **⌘R** refreshes immediately. Removing a watch only removes it from the dashboard. The watchlist, address overrides, and sample interval are stored in local app preferences. CPU history and the activity feed cover the current session.

## How monitoring works

| Source | Discovery and measurements |
| --- | --- |
| Native apps and background processes | Darwin process APIs and AppKit identify running executables and application bundles. Bundle helpers are grouped together. The collector sums resident memory and samples CPU time across the group. TCP listeners and bound, unconnected UDP sockets are associated by PID using the system’s lsof utility. |
| OrbStack and Docker Desktop | The container provider uses read-only Docker Engine API requests over a local Unix socket. It records container state, reported health, image, published host ports, container-only ports, and watched container CPU and memory. It tries OrbStack’s socket first, then Docker Desktop’s socket and the standard local socket. It monitors the first responding engine. |
| Host | Mach host statistics supply CPU load and memory usage. The storage card measures the volume containing the home directory. |

Profiles recognize Jellyfin, Transmission, Syncthing, Glimmer, LM Studio, and UniFi Endpoint. Other visible apps, processes, and local containers can also be added. Known web interfaces are suggested when their ports are observed. For example, if Docker publishes Transmission's container port 9091 at host port 19091, the link uses 19091. For a customized web listener, set its URL under **Configure**.

**Running** describes the observed process or container. Docker health is shown when the engine reports it. LM Studio without a detected standard model-server listener has **Unknown** server state. The dashboard does not probe arbitrary ports or authenticate to any service. macOS permissions can limit which processes, sockets, and counters are visible. Missing measurements display a dash. The first CPU percentage requires two samples, and multicore process or container CPU can exceed 100%.

A watch follows a known native profile, a generic app bundle or executable path, or a container name on the same local engine. Restarting a service can change its PID or container ID without losing its watch. A missing service on a reachable source shows **Offline**. An unavailable source shows **Unknown**. A stopped container retained by Docker shows **Stopped**.

## Extend the project

`ServiceSource` defines the collection interface. `NativeSource.swift` and `DockerSource.swift` implement it, and `Sampler` runs collection off the UI thread. Add service aliases, symbols, and expected web ports in `ServiceProfile.all` in `Models.swift`. The generic monitor and picker consume the same service records as the built-in profiles.
