# Generic subprocess and device-list parser checks

These fixtures only run a local copy of themselves with synthetic inputs. They do **not** locate or run the phone tool, connect to USB, contact the network, or set/clear a location. Run on macOS 14+ from the repository root:

```sh
out=$(mktemp -d)
swiftc -warnings-as-errors -O Sources/Telesm/Phone.swift Tests/TelesmProcessFixtures/ProcessFixtures.swift -o "$out/check"
"$out/check"
```

The child output cap is 256 KiB for structured stdout and 16 KiB for the latest stderr diagnostic. A malformed, oversized, failed or incomplete scan is an error, not an empty device list. The event-driven runner kills and collects **its own direct child** when cancelled or timed out; it does not search for or kill unrelated descendants. A writer inherited by a descendant gets a bounded 500 ms EOF grace after its parent exits. Never substitute live devices or the real tool for these fixtures.
