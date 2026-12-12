import std;
import cloud_controller from "..";
import net;
fn trial(l: i64, mode: i64, state: cloud_controller::Release&) {
    let fd = net::connect_tcp("127.0.0.1", net::local_port(l), 1000); assert(fd > 0);
    let peer = net::accept(l, 1000); assert(peer > 0); defer net::close(peer);
    assert(net::set_timeout(peer, 1000, 1000));
    let target = if mode < 2 { "one" } else { "two" };
    let code = if mode == 0 { 201 } else { if mode == 2 { 409 } else { 200 } };
    let body = str("{\"apiVersion\":\"helm.cattle.io/v1\",\"kind\":\"HelmChart\",\"metadata\":{\"namespace\":\"sys\",\"name\":\"app\",\"uid\":\"u\",\"resourceVersion\":\"", mode + 1, "\"},\"spec\":{\"chart\":\"", target, "\"}}");
    if mode != 1 && mode != 3 { assert(net::write_all(peer, str("HTTP/1.1 ", code, " Reply\r\nContent-Length: ", body.len, "\r\n\r\n", body))); }
    var changed = false;
    let rc = cloud_controller::reconcile(fd, "localhost", "sys", "app", target, if mode == 3 { 20 as i32 } else { 1000 as i32 }, state, changed);
    let expected = [0, 0, 409, -3, 0]; assert(rc == expected[mode] && changed == (mode == 0 || mode == 4));
    assert(state.chart[..] == (if mode == 4 { "two" } else { "one" }));
    var req = str(""); loop { let n = net::read(peer, req, 4096); assert(n >= 0); if n == 0 { break; } }
    if mode == 1 { assert(req.len == 0); } else if mode == 0 { assert(starts_with(req, "POST /apis/helm.cattle.io/v1/namespaces/sys/helmcharts HTTP/1.1")); }
    else { assert(starts_with(req, "PATCH /apis/helm.cattle.io/v1/namespaces/sys/helmcharts/app HTTP/1.1") && find(req, "\"resourceVersion\":\"1\"") >= 0); }
}
fn main() {
    let l = net::listen_tcp("127.0.0.1", 0); assert(l > 0); defer net::close(l);
    var state = cloud_controller::Release { .. }; for i in 5 { trial(l, i, state); } assert(state.version[..] == "5"); print("E2E OK");
}
