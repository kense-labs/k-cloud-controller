namespace cloud_controller;
import std;
import .internal.cloud_controller_val;
import .internal.controller_http;
import net;
import json;
struct Release { ns: u8[..63] = "", name: u8[..63] = "", chart: u8[..2048] = "", uid: u8[..128] = "", version: u8[..255] = "" }
fn controller_diagnostic(rc: i64) -> const u8[:] {
    if rc == 0 { return "ok"; } if rc == 409 { return "conflict, refresh snapshot"; } if rc > 0 { return "service refused"; } if rc == -3 { return "timeout, refetch before retry"; } if rc == -4 { return "unexpected response"; } return "invalid request or transport error";
}
fn label(s: const u8[:]) -> bool {
    if s.len == 0 || s.len > 63 || s[0] == 45 || s[s.len - 1] == 45 { return false; }
    for c in s { if !(c >= 97 && c <= 122) && !(c >= 48 && c <= 57) && c != 45 { return false; } } return true;
}
fn source(s: const u8[:]) -> bool {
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
