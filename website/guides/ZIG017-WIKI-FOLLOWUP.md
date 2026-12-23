# Debugging Zig 0.17.0 builds

Check `zig version` and the executable's `build-info` first. The [migration evidence](evidence/zig-0.17.0.md) identifies the compiler and artifacts behind the original results.

## Missing allocator method

Zig 0.17.0 removed the deprecated `Allocator.dupeZ` wrapper. For an owned, zero-terminated path, use the existing sentinel API.

```zig
const name = try allocator.dupeSentinel(u8, path, 0);
defer allocator.free(name);
```

## Overflow in a small dialog

In `10 + @min(entry_count, 14)`, the bounded count can have type `u4`. Widen it to `u16` before adding ten. Casting the completed sum comes too late. This application bug reproduced with both Zig 0.16.0 and 0.17.0.

## Pinned libvaxis incomplete UTF-8 input (dependency finding)

A four-byte emoji split across two reads disappeared from a saved draft. The cursor still looked right. The pinned libvaxis parser had received only part of the character at the 1,024-byte boundary.

Omagma's [input adapter](../src/terminal/input.zig) holds up to three unfinished bytes for the next read. In an isolated terminal, force each possible split and compare the saved UTF-8 bytes with the input. The [terminal test record](evidence/terminal-0.2.0.md) covers the corrected build.
