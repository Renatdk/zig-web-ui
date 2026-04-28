# zig-web-ui

Experimental SolidJS/Leptos-style UI foundation for Zig.

Current MVP:

- fine-grained reactive core: signals, effects, memos, batching, owner cleanup
- `.zhtml` parser for an HTML-compatible template DSL
- `.zhtml` to Zig renderer-instruction generator
- SSR/string renderer for generated render instructions

Compile a template:

```sh
zig build run -- examples/counter.zhtml /tmp/counter.gen.zig
```

Run tests:

```sh
zig build test
```

Render the counter example through the SSR/string backend:

```sh
zig build example:ssr
```

The generated code targets a tiny renderer interface intentionally shaped for a later DOM/WASM backend:

```zig
try r.open("div");
try r.attr("class", "counter");
try r.textSignal(props.count);
try r.event("click", props.increment);
try r.close("div");
```

The first backend is `StringRenderer`, useful for SSR experiments and snapshot tests.
