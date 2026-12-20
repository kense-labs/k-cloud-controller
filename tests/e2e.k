import std;
import cloud_controller from "..";
import cloud_controller.internal.cloud_controller_val;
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
    var state = cloud_controller::Release { .. }; for i in 5 { trial(l, i, state); } assert(state.version[..] == "5");

    // Lasso WorkQueue: dedupe, dirty-while-processing re-enqueue, backoff, shutdown.
    var q = cloud_controller::WorkQueue { .. };
    assert(cloud_controller::wq_add(q, "kube-system/a", 100) == 0);
    assert(cloud_controller::wq_add(q, "kube-system/a", 100) == 0);
    var got = str("");
    assert(cloud_controller::wq_get(q, 100, got) == 1 && got[..] == "kube-system/a");
    // Re-add while processing -> marks dirty; cannot pop concurrently.
    assert(cloud_controller::wq_add(q, "kube-system/a", 105) == 0);
    got.clear();
    assert(cloud_controller::wq_get(q, 105, got) == 0);
    assert(cloud_controller::wq_done(q, "kube-system/a"));
    // Now popped again!
    assert(cloud_controller::wq_get(q, 105, got) == 1 && got[..] == "kube-system/a");
    assert(cloud_controller::wq_done(q, "kube-system/a"));
    assert(cloud_controller::wq_add_rate_limited(q, "kube-system/a", 200) == 0);
    got.clear();
    assert(cloud_controller::wq_get(q, 204, got) == 0);
    assert(cloud_controller::wq_get(q, 205, got) == 1 && got[..] == "kube-system/a");
    assert(cloud_controller::wq_done(q, "kube-system/a") && cloud_controller::wq_forget(q, "kube-system/a"));
    cloud_controller::wq_shutdown(q);
    assert(cloud_controller::wq_add(q, "kube-system/b", 300) == -3);
    got.clear();
    assert(cloud_controller::wq_get(q, 300, got) == -1);
    assert(cloud_controller::finalizer_plan(true, true, false) == 4 && cloud_controller::finalizer_plan(true, true, true) == 3);

    // Wrangler v3 ObjectSet hash, ownership, pruning, and prune=false protection.
    var owner = cloud_controller::ObjectSetOwner { .. };
    assert(cloud_controller::objectset_init("k3s-addon-coredns", "k3s.cattle.io/v1, Kind=Addon", "coredns", "kube-system", owner));
    assert(owner.hash[..] == "1c51bd9e5b2a4227643750fc283744faefade019");
    let ex1 = cloud_controller::ObjectItem { ns: "kube-system", name: "cm-keep", uid: "u1", version: "1", hash: owner.hash, set_id: owner.set_id, owner_gvk: owner.owner_gvk, owner_name: owner.owner_name, owner_ns: owner.owner_ns, prune_false: false };
    let ex2 = cloud_controller::ObjectItem { ns: "kube-system", name: "cm-del", uid: "u2", version: "2", hash: owner.hash, set_id: owner.set_id, owner_gvk: owner.owner_gvk, owner_name: owner.owner_name, owner_ns: owner.owner_ns, prune_false: false };
    let ex3 = cloud_controller::ObjectItem { ns: "kube-system", name: "cm-noprune", uid: "u3", version: "3", hash: owner.hash, set_id: owner.set_id, owner_gvk: owner.owner_gvk, owner_name: owner.owner_name, owner_ns: owner.owner_ns, prune_false: true };
    let ex4 = cloud_controller::ObjectItem { ns: "kube-system", name: "cm-foreign", uid: "u4", version: "4", hash: owner.hash, set_id: "other-set", owner_gvk: owner.owner_gvk, owner_name: owner.owner_name, owner_ns: owner.owner_ns, prune_false: false };
    let des1 = cloud_controller::ObjectItem { ns: "kube-system", name: "cm-keep", .. };
    let des2 = cloud_controller::ObjectItem { ns: "kube-system", name: "cm-new", .. };
    var ops: cloud_controller::ApplyOp[>..] = [];
    assert(cloud_controller::objectset_plan(owner, [ex1, ex2, ex3, ex4], [des1, des2], ops) && ops.len == 5);
    assert(ops[0].action == 2 && ops[1].action == 1 && ops[2].action == 3 && ops[3].action == 0 && ops[4].action == 0);

    // FeatureGate apply & locked protection
    var gates: cloud_controller::FeatureGate[>..] = [
        cloud_controller::FeatureGate { name: "JobReadyPods", enabled: true, locked: true },
        cloud_controller::FeatureGate { name: "UserNamespacesSupport", enabled: false, locked: false },
    ];
    assert(cloud_controller::feature_gates_apply("UserNamespacesSupport=true,JobReadyPods=true", gates));
    assert(gates[1].enabled && gates[0].enabled);
    assert(!cloud_controller::feature_gates_apply("UserNamespacesSupport=false,JobReadyPods=false", gates));
    assert(gates[1].enabled);

    // PodSecurity Admission
    assert(cloud_controller::psa_parse_level("restricted") == cloud_controller::PSA_RESTRICTED);
    assert(cloud_controller::psa_parse_level("unknown") == -1);
    let safe_pod = cloud_controller::PodSecSpec { .. };
    let priv_pod = cloud_controller::PodSecSpec { privileged: true, .. };
    let root_pod = cloud_controller::PodSecSpec { run_as_non_root: false, .. };
    assert(cloud_controller::psa_admit(cloud_controller::PSA_RESTRICTED, safe_pod));
    assert(!cloud_controller::psa_admit(cloud_controller::PSA_BASELINE, priv_pod));
    assert(cloud_controller::psa_admit(cloud_controller::PSA_BASELINE, root_pod));
    assert(!cloud_controller::psa_admit(cloud_controller::PSA_RESTRICTED, root_pod));
    assert(!cloud_controller::psa_admit(-1, safe_pod));
    exercise_val_branches();
    var wq = cloud_controller::WorkQueue { .. };
    for wi in 64 { assert(cloud_controller::wq_add(wq, str("k", wi), 0) == 0); }
    assert(cloud_controller::wq_add(wq, "overflow", 0) == -2);
    var wq2 = cloud_controller::WorkQueue { .. }; var popped = str("");
    assert(cloud_controller::wq_add_rate_limited(wq2, "r1", 0) == 0 && cloud_controller::wq_get(wq2, 10, popped) == 1 && cloud_controller::wq_done(wq2, "r1") && cloud_controller::wq_add(wq2, "r1", 20) == 0);
    assert(cloud_controller::finalizer_plan(false, true, true) == 2 && cloud_controller::finalizer_plan(false, false, true) == 1);
    assert(!cloud_controller::feature_gates_apply("JobReadyPods=maybe", gates));
    print("E2E OK");
}
fn exercise_val_branches() {
    var vp = cloud_controller_val::Pool { .. };
    let rich = "{\"a\":null,\"b\":true,\"c\":false,\"d\":-7,\"e\":1.5,\"f\":1.0,\"g\":[],\"h\":[1,2],\"i\":{},\"s\":\"\\\"\\\\\\/\\b\\f\\n\\r\\t\\u0041\\u00e9\\u4e2d\\uD83D\\uDE00\"}";
    let rid, rerr = cloud_controller_val::parse_json(vp, rich);
    assert(rid >= 0 && rerr.len == 0);
    let bads = ["", "\"", "\"\\", "\"\\x\"", "\"\\u12\"", "\"\\uGGGG\"", "\"\x01\"", "{1}", "{\"a\"1}", "{\"a\":1", "{\"a\":1 2}", "{\"a\":@}", "[1", "[1 2]", "[@]", "-", "@", "1 2"];
    for b in bads { let bid, berr = cloud_controller_val::parse_json(vp, b); assert(bid < 0 && berr.len > 0); }
    let dup_id, dup_err = cloud_controller_val::parse_json(vp, "{\"a\":1,\"a\":2}"); assert(dup_id >= 0 && dup_err.len == 0);
    let empty_sp = cloud_controller_val::intern(vp, ""); assert(empty_sp.len == 0);
    assert(cloud_controller_val::as_str(vp, rid).len == 0 && cloud_controller_val::as_str(vp, -1).len == 0);
    assert(cloud_controller_val::obj_get(vp, -1, "a") == -1 && cloud_controller_val::obj_get(vp, rid, "nope") == -1);
}
