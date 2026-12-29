// Only scenario snapshots carry data names. Static JSON stays in storage until first use.
// Return a write set, never a replacement for the entire namespace.
(globalThis.__dispatch ??= (() => {
    "use strict";
    let entry, event, api;
    function namespace(snapshot, writes, readOnly) {
        const entries = new Map(Object.entries(snapshot));
        return Object.freeze({
            get(key) { return entries.get(key); },
            set(key, value) {
                if (readOnly) throw TypeError(readOnly);
                if (typeof key !== "string" || value === undefined) throw TypeError();
                entries.set(key, value);
                writes.set(key, {key, value});
            },
            delete(key) {
                if (readOnly) throw TypeError(readOnly);
                if (typeof key !== "string") throw TypeError();
                writes.set(key, {key, remove: true});
                return entries.delete(key);
            }
        });
    }
    const llm = Object.freeze({
        complete(options) { return JSON.parse(__llm(JSON.stringify(options))); }
    });
    const http = Object.freeze({
        request(options) { return JSON.parse(__http(JSON.stringify(options))); }
    });
    const stringify = JSON.stringify;
    {
        const repeat = String.prototype.repeat;
        String.prototype.repeat = function(count) {
            const n = Number(count), s = String(this);
            if (n * s.length > __limit) throw RangeError();
            return repeat.call(s, n);
        };
    }
    const kv = new Map(), commitKv = new Map();
    return (input) => {
        const snapshot = JSON.parse(input);
        event = snapshot[0];
        const streaming = event.event === "on_stream_delta";
        kv.clear();
        commitKv.clear();
        if (snapshot.length > 1) {
            const [, global, local, ids, names] = snapshot;
            const list = Array.isArray(ids) ? ids : [];
            const preview = event.isPreview === true && "Preview storage is read-only";
            const host = {
                commitKv: namespace(local, commitKv, __onError ? "on_error commitKv is read-only" : preview),
                assets: Object.freeze({list: () => list.slice()}),
            };
            if (Array.isArray(names)) {
                const cache = new Map();
                const denied = () => { throw TypeError("剧本脚本仅允许局内存储与只读数据，禁止全局 KV、HTTP 和模型调用"); };
                Object.defineProperty(host, "kv", {get: denied});
                host.http = Object.freeze({request: denied});
                host.llm = Object.freeze({complete: denied});
                host.data = Object.freeze({
                    list: () => names.slice(),
                    get(name) {
                        if (!names.includes(name)) return undefined;
                        if (!cache.has(name)) {
                            // This parsed copy belongs to this snapshot only.
                            cache.set(name, JSON.parse(__data(name)));
                        }
                        return cache.get(name);
                    }
                });
            } else {
                host.http = http;
                host.llm = llm;
                host.kv = namespace(global, kv, preview);
            }
            api = Object.freeze(host);
        }
        // A non-stream call may capture the current event or KV in its module scope.
        // Keep closures only across deltas of the same stream.
        const module = {};
        if (typeof entry !== "function") entry = (() => {
            /*BODY*/
            return typeof handle === "function" ? handle : module.exports;
        })();
        const result = typeof entry === "function" ? entry(event, api) : entry;
        if (!result || typeof result !== "object" || Array.isArray(result) || result instanceof Promise)
            throw TypeError();
        // A text-only delta needs no envelope or write set on the VM boundary.
        if (streaming && !kv.size && !commitKv.size) {
            const {emit, emitThinking, hookState} = result;
            if (typeof emit === "string" && emitThinking === undefined && hookState === undefined)
                return stringify(emit);
        }
        // Stop expanding repeated references before materializing a huge JSON string.
        // Rust checks the exact final UTF-8 length, including escaping and framing.
        let remaining = __limit;
        const output = stringify({result, kv: [...kv.values()], commitKv: [...commitKv.values()]}, (key, value) => {
            remaining -= typeof value === "string" ? value.length + 1 : 1;
            if (remaining < 0 || (Array.isArray(value) && value.length > remaining)) throw RangeError();
            return value;
        });
        if (!streaming) {
            // Do not pin the last prompt, assets or KV in an idle worker.
            entry = event = api = undefined;
            kv.clear();
            commitKv.clear();
        }
        return output;
    };
})())(__input())
