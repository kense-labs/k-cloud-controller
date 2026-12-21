namespace cloud_controller;
import std;
import .internal.cloud_controller_val;
import .internal.controller_http;
import net;
import json;
struct Release { ns: u8[..63] = "", name: u8[..63] = "", chart: u8[..2048] = "", uid: u8[..128] = "", version: u8[..255] = "" }
inline fn controller_diagnostic(rc: i64) -> const u8[:] {
    if rc == 0 { return "ok"; } if rc == 409 { return "conflict, refresh snapshot"; } if rc > 0 { return "service refused"; } if rc == -3 { return "timeout, refetch before retry"; } if rc == -4 { return "unexpected response"; } return "invalid request or transport error";
}
inline fn label(s: const u8[:]) -> bool {
    if s.len == 0 || s.len > 63 || s[0] == 45 || s[s.len - 1] == 45 { return false; }
    for c in s { if !(c >= 97 && c <= 122) && !(c >= 48 && c <= 57) && c != 45 { return false; } } return true;
}
inline fn source(s: const u8[:]) -> bool {
    if s.len == 0 || s.len > 2048 { return false; } for c in s { if c <= 32 || c == 127 { return false; } } return true;
}
fn confirm(code: i64, body: const u8[:], ns: const u8[:], name: const u8[:], target: const u8[:], state: Release&, changed: bool&) -> i64 {
    if code != 200 && code != 201 { return if code == 0 { -1 } else { code }; }
    if body.len > 1048576 { return -4; }
    var p = cloud_controller_val::Pool { .. }; let root, err = cloud_controller_val::parse_json(p, body); if err.len != 0 || root < 0 { return -4; }
    if cloud_controller_val::obj_get_str(p, root, "kind") != "HelmChart" || cloud_controller_val::obj_get_str(p, root, "apiVersion") != "helm.cattle.io/v1" { return -4; }
    let meta = cloud_controller_val::obj_get(p, root, "metadata");
    let uid = cloud_controller_val::obj_get_str(p, meta, "uid"); let rv = cloud_controller_val::obj_get_str(p, meta, "resourceVersion");
    if uid.len == 0 || uid.len > 128 || rv.len == 0 || rv.len > 255 || contains(uid, 0) || contains(rv, 0) { return -4; }
    if !label(ns) || !label(name) || !source(target) || cloud_controller_val::obj_get_str(p, meta, "name") != name || cloud_controller_val::obj_get_str(p, meta, "namespace") != ns { return -4; }
    if state.uid.len > 0 && (state.uid[..] != uid || state.ns[..] != ns || state.name[..] != name || state.version[..] == rv) { return -4; }
    let spec = cloud_controller_val::obj_get(p, root, "spec");
    if cloud_controller_val::obj_get_str(p, spec, "chart") != target { return -4; }
    state = Release { ns, name, target, uid, rv }; changed = true; return 0;
}
// Reconcile only spec.chart. Empty state denotes absence confirmed by the caller.
// Every path consumes the connected socket. A write timeout requires a fresh read.
fn reconcile(fd: i64, host: const u8[:], ns: const u8[:], name: const u8[:], target: const u8[:], ms: i32, state: Release&, changed: bool&) -> i64 {
    if fd <= 0 { return -1; }
    if !label(name) || !label(ns) || !source(target) || ms <= 0 || host.len == 0 || host.len > 255 { net::close(fd); return -1; }
    let create = state.uid.len == 0;
    if create {
        if state.name.len != 0 || state.version.len != 0 || state.chart.len != 0 || state.ns.len != 0 { net::close(fd); return -1; }
    } else {
        if state.ns[..] != ns || state.name[..] != name || state.version.len == 0 { net::close(fd); return -1; }
        if state.chart[..] == target { net::close(fd); changed = false; return 0; }
    }
    var path = str("/apis/helm.cattle.io/v1/namespaces/", ns, "/helmcharts");
    var body = str("{\"apiVersion\":\"helm.cattle.io/v1\",\"kind\":\"HelmChart\",\"metadata\":{\"namespace\":\"", ns, "\",\"name\":\"", name, "\"");
    if !create {
        path.push(47); path.append(name); body.append(",\"resourceVersion\":"); json::format_string(body, state.version);
        body.append(",\"uid\":"); json::format_string(body, state.uid);
    }
    body.append("},\"spec\":{\"chart\":"); json::format_string(body, target); body.append("}}");
    var reply = str(""); let rc = controller_http::send(fd, create, body, host, path, 1048576, ms, reply);
    return confirm(rc, reply, ns, name, target, state, changed);
}

// Lasso bounded controller workqueue (dedupe, dirty-while-processing re-enqueue, rate limit, shutdown).
struct WQEntry {
    active:     bool      = false,
    queued:     bool      = false,
    processing: bool      = false,
    dirty:      bool      = false,
    requeues:   i64       = 0,
    ready_ms:   i64       = 0,
    seq:        i64       = 0,
    key:        u8[..128] = "",
}
struct WorkQueue {
    items:    WQEntry[64] = [WQEntry { .. }; 64],
    next_seq: i64         = 1,
    shutdown: bool        = false,
}
inline fn wq_find(q: const WorkQueue&, key: const u8[:]) -> i64 {
    for i in 64 { if q.items[i].active && q.items[i].key[..] == key { return i; } }
    return -1;
}
inline fn wq_free_slot(q: const WorkQueue&) -> i64 {
    for i in 64 { if !q.items[i].active { return i; } }
    return -1;
}
fn wq_add_after(q: WorkQueue&, key: const u8[:], now_ms: i64, delay_ms: i64) -> i64 {
    if q.shutdown { return -3; }
    if key.len == 0 || key.len > 128 || now_ms < 0 || delay_ms < 0 || delay_ms > 86400000 { return -1; }
    let due = now_ms + delay_ms;
    var idx = wq_find(q, key);
    if idx < 0 {
        idx = wq_free_slot(q);
        if idx < 0 { return -2; }
        q.items[idx] = WQEntry { active: true, queued: true, ready_ms: due, seq: q.next_seq, key: key, .. };
        q.next_seq += 1;
        return 0;
    }
    if q.items[idx].processing {
        if !q.items[idx].dirty || due < q.items[idx].ready_ms { q.items[idx].ready_ms = due; }
        q.items[idx].dirty = true;
        return 0;
    }
    if q.items[idx].queued {
        if due < q.items[idx].ready_ms { q.items[idx].ready_ms = due; }
        return 0;
    }
    q.items[idx].queued = true;
    q.items[idx].ready_ms = due;
    q.items[idx].seq = q.next_seq;
    q.next_seq += 1;
    return 0;
}
inline fn wq_add(q: WorkQueue&, key: const u8[:], now_ms: i64) -> i64 {
    return wq_add_after(q, key, now_ms, 0);
}
fn wq_add_rate_limited(q: WorkQueue&, key: const u8[:], now_ms: i64) -> i64 {
    if q.shutdown { return -3; }
    if key.len == 0 || key.len > 128 || now_ms < 0 { return -1; }
    var idx = wq_find(q, key);
    var tries: i64 = 0;
    if idx >= 0 { tries = q.items[idx].requeues; }
    var delay: i64 = 5;
    let steps = if tries > 14 { 14 } else { tries };
    for s in steps { delay = min(delay * 2, 60000); }
    let rc = wq_add_after(q, key, now_ms, delay);
    if rc == 0 {
        idx = wq_find(q, key);
        if idx >= 0 && q.items[idx].requeues < 1000 { q.items[idx].requeues += 1; }
    }
    return rc;
}
// Returns 1=popped, 0=none ready, -1=shutdown and drained.
fn wq_get(q: WorkQueue&, now_ms: i64, out: u8[>..]&) -> i64 {
    if now_ms < 0 || out.len != 0 { return -2; }
    var best = -1;
    var best_seq: i64 = 9223372036854775807;
    var any_queued = false;
    for i in 64 {
        let e = q.items[i];
        if !e.active || !e.queued || e.processing { continue; }
        any_queued = true;
        if e.ready_ms <= now_ms && e.seq < best_seq {
            best = i; best_seq = e.seq;
        }
    }
    if best >= 0 {
        q.items[best].queued = false;
        q.items[best].processing = true;
        q.items[best].dirty = false;
        out.append(q.items[best].key);
        return 1;
    }
    if q.shutdown && !any_queued { return -1; }
    return 0;
}
fn wq_done(q: WorkQueue&, key: const u8[:]) -> bool {
    let idx = wq_find(q, key);
    if idx < 0 || !q.items[idx].processing { return false; }
    q.items[idx].processing = false;
    if q.items[idx].dirty {
        q.items[idx].dirty = false;
        q.items[idx].queued = true;
        q.items[idx].seq = q.next_seq;
        q.next_seq += 1;
    } else if !q.items[idx].queued && q.items[idx].requeues == 0 {
        q.items[idx] = WQEntry { .. };
    }
    return true;
}
fn wq_forget(q: WorkQueue&, key: const u8[:]) -> bool {
    let idx = wq_find(q, key);
    if idx < 0 { return false; }
    q.items[idx].requeues = 0;
    if !q.items[idx].queued && !q.items[idx].processing && !q.items[idx].dirty {
        q.items[idx] = WQEntry { .. };
    }
    return true;
}
inline fn wq_shutdown(q: WorkQueue&) { q.shutdown = true; }

// Lasso finalizer lifecycle: 0=NOOP_GONE, 1=ADD_FINALIZER, 2=SYNC_ACTIVE, 3=REMOVE_FINALIZER, 4=KEEP_RETRY.
fn finalizer_plan(deleting: bool, has_finalizer: bool, handler_ok: bool) -> i64 {
    if !deleting {
        return if has_finalizer { 2 } else { 1 };
    }
    if !has_finalizer { return 0; }
    return if handler_ok { 3 } else { 4 };
}

// Wrangler v3 ObjectSet SHA-1 hash, ownership verification, and multi-object apply/prune planner.
inline fn rotl32(v: u32, n: u32) -> u32 { return (v << n) | (v >> (32 - n)); }
fn sha1_hex(data: const u8[:], out: u8[>..]&) {
    var h0: u32 = 0x67452301; var h1: u32 = 0xefcdab89; var h2: u32 = 0x98badcfe; var h3: u32 = 0x10325476; var h4: u32 = 0xc3d2e1f0;
    var msg = str(data);
    msg.push(128);
    while msg.len % 64 != 56 { msg.push(0); }
    let bits: u64 = (data.len as u64) * 8;
    for j in 8 { msg.push(((bits >> ((7 - j) * 8) as u64) & 255) as! u8); }
    var w: u32[80] = [0; 80];
    for chunk in msg.len / 64 {
        let base = chunk * 64;
        for i in 16 {
            let p = base + i * 4;
            w[i] = ((msg[p] as u32) << 24) | ((msg[p + 1] as u32) << 16) | ((msg[p + 2] as u32) << 8) | msg[p + 3];
        }
        for i in 16..80 { w[i] = rotl32(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1); }
        var a = h0; var b = h1; var c = h2; var d = h3; var e = h4;
        for i in 80 {
            var f: u32 = 0; var k: u32 = 0;
            if i < 20 { f = (b & c) | ((~b) & d); k = 0x5a827999; }
            else if i < 40 { f = b ^ c ^ d; k = 0x6ed9eba1; }
            else if i < 60 { f = (b & c) | (b & d) | (c & d); k = 0x8f1bbcdc; }
            else { f = b ^ c ^ d; k = 0xca62c1d6; }
            let temp = rotl32(a, 5) + f + e + k + w[i];
            e = d; d = c; c = rotl32(b, 30); b = a; a = temp;
        }
        h0 = h0 + a; h1 = h1 + b; h2 = h2 + c; h3 = h3 + d; h4 = h4 + e;
    }
    let words: u32[5] = [h0, h1, h2, h3, h4];
    let hex = "0123456789abcdef";
    for i in 5 {
        for shift in [28, 24, 20, 16, 12, 8, 4, 0] {
            out.push(hex[((words[i] >> (shift as u32)) & 15) as i64]);
        }
    }
}
struct ObjectSetOwner {
    set_id:     u8[..128] = "",
    owner_gvk:  u8[..128] = "",
    owner_name: u8[..128] = "",
    owner_ns:   u8[..63]  = "",
    hash:       u8[..40]  = "",
}
struct ObjectItem {
    ns:          u8[..63]  = "",
    name:        u8[..63]  = "",
    uid:         u8[..128] = "",
    version:     u8[..255] = "",
    hash:        u8[..40]  = "",
    set_id:      u8[..128] = "",
    owner_gvk:   u8[..128] = "",
    owner_name:  u8[..128] = "",
    owner_ns:    u8[..63]  = "",
    prune_false: bool      = false,
}
// Action: 0=KEEP, 1=CREATE, 2=UPDATE, 3=DELETE.
struct ApplyOp {
    action:  i64       = 0,
    ns:      u8[..63]  = "",
    name:    u8[..63]  = "",
    uid:     u8[..128] = "",
    version: u8[..255] = "",
}
fn objectset_hash(set_id: const u8[:], owner_gvk: const u8[:], owner_name: const u8[:], owner_ns: const u8[:], out: u8[>..]&) -> bool {
    if out.len != 0 || (set_id.len == 0 && owner_name.len == 0) { return false; }
    if set_id.len > 128 || owner_gvk.len > 128 || owner_name.len > 128 || owner_ns.len > 63 { return false; }
    var buf = str(set_id, owner_gvk, owner_name, owner_ns);
    sha1_hex(buf, out);
    return true;
}
fn objectset_init(set_id: const u8[:], owner_gvk: const u8[:], owner_name: const u8[:], owner_ns: const u8[:], out: ObjectSetOwner&) -> bool {
    var h = str("");
    if !objectset_hash(set_id, owner_gvk, owner_name, owner_ns, h) { return false; }
    out = ObjectSetOwner { set_id: set_id, owner_gvk: owner_gvk, owner_name: owner_name, owner_ns: owner_ns, hash: h };
    return true;
}
fn objectset_owned(owner: const ObjectSetOwner&, item: const ObjectItem&) -> bool {
    if owner.hash.len != 40 || item.hash[..] != owner.hash[..] { return false; }
    return item.set_id[..] == owner.set_id[..]
        && item.owner_gvk[..] == owner.owner_gvk[..]
        && item.owner_name[..] == owner.owner_name[..]
        && item.owner_ns[..] == owner.owner_ns[..];
}
fn objectset_plan(owner: const ObjectSetOwner&, existing: const ObjectItem[:], desired: const ObjectItem[:], ops_out: ApplyOp[>..]&) -> bool {
    if owner.hash.len != 40 || ops_out.len != 0 || existing.len > 128 || desired.len > 128 { return false; }
    var staged: ApplyOp[>..] = [];
    for i in desired.len {
        let d = desired[i];
        if !label(d.ns) || !label(d.name) { return false; }
        for k in i { if desired[k].ns[..] == d.ns[..] && desired[k].name[..] == d.name[..] { return false; } }
        var found = -1;
        for j in existing.len {
            if existing[j].ns[..] == d.ns[..] && existing[j].name[..] == d.name[..] { found = j; break; }
        }
        if found >= 0 {
            staged.push(ApplyOp { action: 2, ns: d.ns, name: d.name, uid: existing[found].uid, version: existing[found].version });
        } else {
            staged.push(ApplyOp { action: 1, ns: d.ns, name: d.name, .. });
        }
    }
    for j in existing.len {
        let ex = existing[j];
        var in_desired = false;
        for i in desired.len {
            if desired[i].ns[..] == ex.ns[..] && desired[i].name[..] == ex.name[..] { in_desired = true; break; }
        }
        if in_desired { continue; }
        if objectset_owned(owner, ex) && !ex.prune_false {
            staged.push(ApplyOp { action: 3, ns: ex.ns, name: ex.name, uid: ex.uid, version: ex.version });
        } else {
            staged.push(ApplyOp { action: 0, ns: ex.ns, name: ex.name, uid: ex.uid, version: ex.version });
        }
    }
    for i in staged.len { ops_out.push(staged[i]); }
    return true;
}
fn objectset_cm_doc(owner: const ObjectSetOwner&, ns: const u8[:], name: const u8[:], key: const u8[:], val: const u8[:], revision: const u8[:], prune_false: bool) -> u8[>..] {
    if owner.hash.len != 40 || !label(ns) || !label(name) || key.len == 0 || key.len > 63 { return str(""); }
    var doc = str("{\"apiVersion\":\"v1\",\"kind\":\"ConfigMap\",\"metadata\":{\"namespace\":\"", ns, "\",\"name\":\"", name, "\"");
    if revision.len > 0 { doc.append(",\"resourceVersion\":"); json::format_string(doc, revision); }
    doc.append(",\"labels\":{\"objectset.rio.cattle.io/hash\":\"");
    doc.append(owner.hash); doc.push('"');
    if prune_false { doc.append(",\"objectset.rio.cattle.io/prune\":\"false\""); }
    doc.append("},\"annotations\":{\"objectset.rio.cattle.io/id\":");
    json::format_string(doc, owner.set_id);
    if owner.owner_gvk.len > 0 {
        doc.append(",\"objectset.rio.cattle.io/owner-gvk\":"); json::format_string(doc, owner.owner_gvk);
        doc.append(",\"objectset.rio.cattle.io/owner-name\":"); json::format_string(doc, owner.owner_name);
        doc.append(",\"objectset.rio.cattle.io/owner-namespace\":"); json::format_string(doc, owner.owner_ns);
    }
    doc.append("}},\"data\":{");
    json::format_string(doc, key); doc.push(':'); json::format_string(doc, val);
    doc.append("}}");
    return doc;
}
inline fn json_str_of(obj: json::Node?, key: const u8[:]) -> const u8[:] {
    let m = json::member(obj, key);
    let s, ok = json::as_string(m);
    return if ok { s } else { "" };
}
fn objectset_parse_list(raw: const u8[:], out: ObjectItem[>..]&) -> bool {
    if raw.len == 0 || raw.len > 1048576 || out.len != 0 { return false; }
    var nodes: json::Node[>..] = []; var decoded = str("");
    let root, err = json::parse(raw, nodes, decoded);
    if err.len > 0 || json_str_of(root, "kind") != "ConfigMapList" { return false; }
    let items = json::member(root, "items");
    guard items else { return false; }
    match items.val { Arr => {}, _ => { return false; }, }
    var staged: ObjectItem[>..] = [];
    var p = items.first;
    while p {
        if staged.len >= 128 { return false; }
        let meta = json::member(p, "metadata");
        guard meta else { return false; }
        let ns = json_str_of(meta, "namespace");
        let name = json_str_of(meta, "name");
        let uid = json_str_of(meta, "uid");
        let rv = json_str_of(meta, "resourceVersion");
        if !label(ns) || !label(name) || uid.len == 0 || rv.len == 0 { return false; }
        let lbls = json::member(meta, "labels");
        let anns = json::member(meta, "annotations");
        let h = json_str_of(lbls, "objectset.rio.cattle.io/hash");
        let pf = json_str_of(lbls, "objectset.rio.cattle.io/prune") == "false";
        let sid = json_str_of(anns, "objectset.rio.cattle.io/id");
        let ogvk = json_str_of(anns, "objectset.rio.cattle.io/owner-gvk");
        let oname = json_str_of(anns, "objectset.rio.cattle.io/owner-name");
        let ons = json_str_of(anns, "objectset.rio.cattle.io/owner-namespace");
        if h.len > 40 || sid.len > 128 || ogvk.len > 128 || oname.len > 128 || ons.len > 63 { return false; }
        staged.push(ObjectItem {
            ns:     ns, name: name, uid: uid, version: rv, hash: h,
            set_id: sid, owner_gvk: ogvk, owner_name: oname, owner_ns: ons, prune_false: pf,
        });
        p .= p.next;
    }
    for i in staged.len { out.push(staged[i]); }
    return true;
}

// ---- k8s.io/kubernetes Feature Gates & PodSecurity Admission ----

struct FeatureGate {
    name:    u8[..64] = "",
    enabled: bool     = false,
    locked:  bool     = false,
}

fn feature_gates_apply(spec: const u8[:], gates: FeatureGate[>..]&) -> bool {
    if spec.len == 0 { return true; }
    if spec.len > 4096 || contains(spec, 0) { return false; }
    var work: FeatureGate[>..] = [];
    var seen: bool[>..]        = [];
    for i in gates.len {
        work.push(gates[i]);
        seen.push(false);
    }
    var pos: i64 = 0;
    while pos <= spec.len {
        var end = pos;
        while end < spec.len && spec[end] != ',' { end += 1; }
        let pair = spec[pos..end];
        if pair.len == 0 { return false; }
        let eq = find(pair, "=");
        if eq <= 0 || eq + 1 >= pair.len { return false; }
        let k = pair[0..eq];
        let v = pair[eq + 1..];
        var val = false;
        if v == "true" { val = true; }
        else if v == "false" { val = false; }
        else { return false; }
        var idx: i64 = -1;
        for i in work.len {
            if work[i].name[..] == k { idx = i; break; }
        }
        if idx < 0 || seen[idx] { return false; }
        seen[idx] = true;
        if work[idx].locked {
            if work[idx].locked && work[idx].enabled != val { return false; }
        }
        work[idx].enabled = val;
        if end == spec.len { break; }
        pos = end + 1;
    }
    for i in work.len { gates[i] = work[i]; }
    return true;
}

let PSA_PRIVILEGED: i32 = 0;
let PSA_BASELINE:   i32 = 1;
let PSA_RESTRICTED: i32 = 2;

struct PodSecSpec {
    host_network:    bool = false,
    host_pid:        bool = false,
    privileged:      bool = false,
    run_as_non_root: bool = true,
    allow_priv_esc:  bool = false,
    read_only_root:  bool = true,
}

inline fn psa_parse_level(s: const u8[:]) -> i32 {
    if s == "privileged" { return PSA_PRIVILEGED; }
    if s == "baseline" { return PSA_BASELINE; }
    if s == "restricted" { return PSA_RESTRICTED; }
    return -1;
}

fn psa_admit(level: i32, pod: const PodSecSpec&) -> bool {
    if level == PSA_PRIVILEGED { return true; }
    if level == PSA_BASELINE {
        return !pod.host_network && !pod.host_pid && !pod.privileged;
    }
    if level == PSA_RESTRICTED {
        return !pod.host_network && !pod.host_pid && !pod.privileged && pod.run_as_non_root && !pod.allow_priv_esc;
    }
    return false;
}
