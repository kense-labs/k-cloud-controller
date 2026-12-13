import std;
import cloud_controller from "..";
fn law(index: i64, expected: bool, actual: bool, post: bool) {
    print(index, " ", if expected { 1 } else { 0 }, " ", if actual { 1 } else { 0 }, " ", if post { 1 } else { 0 });
}
fn main() {
    let codes = [200, 201, 403, 409, 500, -3]; var n = 0;
    for i in 6 { for old in 2 { for uid in 2 { for version in 2 { for value in 2 { for wrong in 2 {
        var state = cloud_controller::Release { .. }; if old == 1 { state = cloud_controller::Release { "sys", "app", "old", "a", "v1" }; }
        let id = if uid == 0 { "a" } else { "b" }; let rv = if version == 0 { "v1" } else { "v2" }; let chart = if value == 0 { "new" } else { "old" }; let ns = if wrong == 0 { "sys" } else { "abc" };
        let body = str("{\"apiVersion\":\"helm.cattle.io/v1\",\"kind\":\"HelmChart\",\"metadata\":{\"name\":\"app\",\"namespace\":\"", ns, "\",\"uid\":\"", id, "\",\"resourceVersion\":\"", rv, "\"},\"spec\":{\"chart\":\"", chart, "\"}}");
        var changed = false; let rc = cloud_controller::confirm(codes[i], body, "sys", "app", "new", state, changed);
        let ok = i < 2 && wrong == 0 && value == 0 && (old == 0 || (uid == 0 && version == 1));
        let post = if ok { changed && state.chart[..] == "new" && state.version[..] == rv && state.uid[..] == id } else { !changed && (if old == 0 { state.uid.len == 0 } else { state.chart[..] == "old" && state.version[..] == "v1" }) };
        law(n, ok, rc == 0, post); n += 1;
    } } } } } }

    // 192..239 (48): Lasso WorkQueue behavior (dedupe, dirty re-enqueue, backoff, shutdown, bounds).
    for mode in 8 { for sub in 6 {
        var q = cloud_controller::WorkQueue { .. };
        var got = str("");
        var want = true; var actual = true; var post = true;
        if mode == 0 {
            // Basic add + dedupe + get + done.
            let rc1 = cloud_controller::wq_add(q, "ns/k", 100);
            let rc2 = cloud_controller::wq_add(q, "ns/k", 100);
            let g1 = cloud_controller::wq_get(q, 100, got);
            let d1 = cloud_controller::wq_done(q, "ns/k");
            var got2 = str("");
            let g2 = cloud_controller::wq_get(q, 100, got2);
            actual = rc1 == 0 && rc2 == 0 && g1 == 1 && d1 && g2 == 0;
            post = got[..] == "ns/k" && got2.len == 0;
        } else if mode == 1 {
            // Dirty-while-processing re-enqueues on wq_done, never popped concurrently.
            let _ = cloud_controller::wq_add(q, "ns/k", 100);
            let g1 = cloud_controller::wq_get(q, 100, got);
            let a2 = cloud_controller::wq_add(q, "ns/k", 100 + sub);
            var conc = str("");
            let gc = cloud_controller::wq_get(q, 100 + sub, conc);
            let d1 = cloud_controller::wq_done(q, "ns/k");
            var g2s = str("");
            let g2 = cloud_controller::wq_get(q, 100 + sub, g2s);
            actual = g1 == 1 && a2 == 0 && gc == 0 && d1 && g2 == 1;
            post = conc.len == 0 && g2s[..] == "ns/k";
        } else if mode == 2 {
            // Rate-limited exponential backoff (5, 10, 20, 40, 80, 160 ms).
            var delay: i64 = 5;
            for step in sub {
                let _ = cloud_controller::wq_add_rate_limited(q, "ns/r", 1000);
                got.clear();
                let _ = cloud_controller::wq_get(q, 1000 + delay, got);
                let _ = cloud_controller::wq_done(q, "ns/r");
                delay = min(delay * 2, 60000);
            }
            let rc = cloud_controller::wq_add_rate_limited(q, "ns/r", 10000);
            var early = str("");
            let ge = cloud_controller::wq_get(q, 10000 + delay - 1, early);
            got.clear();
            let gr = cloud_controller::wq_get(q, 10000 + delay, got);
            actual = rc == 0 && ge == 0 && gr == 1;
            post = early.len == 0 && got[..] == "ns/r";
        } else if mode == 3 {
            // wq_forget resets backoff back to 5ms.
            let _ = cloud_controller::wq_add_rate_limited(q, "ns/f", 100);
            let _ = cloud_controller::wq_get(q, 200, got);
            let _ = cloud_controller::wq_done(q, "ns/f");
            let fg = cloud_controller::wq_forget(q, "ns/f");
            let _ = cloud_controller::wq_add_rate_limited(q, "ns/f", 500 + sub);
            var g2 = str("");
            let r1 = cloud_controller::wq_get(q, 504 + sub, g2);
            let r2 = cloud_controller::wq_get(q, 505 + sub, g2);
            actual = fg && r1 == 0 && r2 == 1;
            post = g2[..] == "ns/f";
        } else if mode == 4 {
            // Earlier deadline wins on duplicate add_after.
            let _ = cloud_controller::wq_add_after(q, "ns/d", 100, 50);
            let _ = cloud_controller::wq_add_after(q, "ns/d", 100, 10 + sub);
            var early = str("");
            let r1 = cloud_controller::wq_get(q, 109 + sub, early);
            let r2 = cloud_controller::wq_get(q, 110 + sub, got);
            actual = r1 == 0 && r2 == 1;
            post = early.len == 0 && got[..] == "ns/d";
        } else if mode == 5 {
            // FIFO ordering across distinct keys.
            let k1 = str("ns/a", sub); let k2 = str("ns/b", sub);
            let _ = cloud_controller::wq_add(q, k1, 10);
            let _ = cloud_controller::wq_add(q, k2, 10);
            var g1 = str(""); var g2 = str("");
            let r1 = cloud_controller::wq_get(q, 10, g1);
            let r2 = cloud_controller::wq_get(q, 10, g2);
            actual = r1 == 1 && r2 == 1;
            post = g1[..] == k1[..] && g2[..] == k2[..];
        } else if mode == 6 {
            // Shutdown rejects new adds, drains existing, then returns -1.
            let _ = cloud_controller::wq_add(q, "ns/s", 10);
            cloud_controller::wq_shutdown(q);
            let radd = cloud_controller::wq_add(q, "ns/new", 10 + sub);
            let g1 = cloud_controller::wq_get(q, 10 + sub, got);
            let _ = cloud_controller::wq_done(q, "ns/s");
            var g2 = str("");
            let r2 = cloud_controller::wq_get(q, 10 + sub, g2);
            actual = radd == -3 && g1 == 1 && r2 == -1;
            post = got[..] == "ns/s" && g2.len == 0;
        } else {
            // Invalid inputs rejected cleanly.
            want = false;
            let rc = if sub == 0 { cloud_controller::wq_add(q, "", 10) }
                else if sub == 1 { cloud_controller::wq_add(q, "ns/x", -1) }
                else if sub == 2 { cloud_controller::wq_add_after(q, "ns/x", 10, -5) }
                else if sub == 3 { if cloud_controller::wq_done(q, "missing") { 0 } else { -1 } }
                else if sub == 4 { if cloud_controller::wq_forget(q, "missing") { 0 } else { -1 } }
                else { var non = str("x"); cloud_controller::wq_get(q, 10, non) };
            actual = rc == 0;
            post = true;
        }
        law(n, want, actual, post); n += 1;
    } }

    // 240..255 (16): Lasso finalizer_plan (never removes finalizer on handler error).
    for rep in 2 { for del_i in 2 { for fin_i in 2 { for ok_i in 2 {
        let del = del_i == 1; let fin = fin_i == 1; let hok = ok_i == 1;
        let act = cloud_controller::finalizer_plan(del, fin, hok);
        let want_act = if !del { if fin { 2 } else { 1 } } else if !fin { 0 } else if hok { 3 } else { 4 };
        let safe_remove = act != 3 || (del && fin && hok);
        law(n, true, act == want_act, safe_remove); n += 1;
    } } } }

    // 256..271 (16): Wrangler objectset_hash vectors & objectset_owned strict tuple check.
    var ow = cloud_controller::ObjectSetOwner { .. };
    let ok_init = cloud_controller::objectset_init("k3s-addon-coredns", "k3s.cattle.io/v1, Kind=Addon", "coredns", "kube-system", ow);
    law(n, true, ok_init, ow.hash[..] == "1c51bd9e5b2a4227643750fc283744faefade019"); n += 1;
    var h2 = str("");
    law(n, true, cloud_controller::objectset_hash("k3s-addon-traefik", "", "", "", h2), h2[..] == "065f9874a5a7330a4465619cb466cd334b2b68aa"); n += 1;
    var h3 = str("");
    law(n, true, cloud_controller::objectset_hash("set-a", "v1, Kind=ConfigMap", "owner-a", "default", h3), h3[..] == "0262a8c0a0384727284deb0de6c7830df659da6d"); n += 1;
    var h4 = str("");
    law(n, false, cloud_controller::objectset_hash("", "", "", "", h4), h4.len == 0); n += 1;
    var h5 = str("keep");
    law(n, false, cloud_controller::objectset_hash("s", "", "", "", h5), h5[..] == "keep"); n += 1;
    // 11 ownership checks: exact match vs hash mismatch vs each annotation field spoofed.
    for k in 11 {
        let item = cloud_controller::ObjectItem {
            ns:          "kube-system", name: "cm", uid: "u1", version: "1",
            hash:        if k == 1 { "0000000000000000000000000000000000000000" } else if k == 2 { "" } else { ow.hash[..] },
            set_id:      if k == 3 || k == 7 { "other-set" } else { ow.set_id[..] },
            owner_gvk:   if k == 4 || k == 8 { "v1, Kind=Secret" } else { ow.owner_gvk[..] },
            owner_name:  if k == 5 || k == 9 { "other" } else { ow.owner_name[..] },
            owner_ns:    if k == 6 || k == 10 { "default" } else { ow.owner_ns[..] },
            prune_false: false,
        };
        law(n, k == 0, cloud_controller::objectset_owned(ow, item), true); n += 1;
    }

    // 272..335 (64): Wrangler objectset_plan across desired x existing x hash x owner x prune_false x foreign_sibling.
    for in_d in 2 { for in_e in 2 { for hm in 2 { for om in 2 { for pf in 2 { for sib in 2 {
        var existing: cloud_controller::ObjectItem[>..] = [];
        if in_e == 1 {
            existing.push(cloud_controller::ObjectItem {
                ns:          "kube-system", name: "target", uid: "ut", version: "9",
                hash:        if hm == 1 { ow.hash[..] } else { "0000000000000000000000000000000000000000" },
                set_id:      if om == 1 { ow.set_id[..] } else { "foreign" },
                owner_gvk:   ow.owner_gvk, owner_name: ow.owner_name, owner_ns: ow.owner_ns,
                prune_false: pf == 1,
            });
        }
        if sib == 1 {
            existing.push(cloud_controller::ObjectItem {
                ns:        "kube-system", name: "foreign-cm", uid: "uf", version: "2",
                hash:      "1111111111111111111111111111111111111111", set_id: "other",
                owner_gvk: ow.owner_gvk, owner_name: "other", owner_ns: "kube-system", prune_false: false,
            });
        }
        var desired: cloud_controller::ObjectItem[>..] = [];
        if in_d == 1 {
            desired.push(cloud_controller::ObjectItem { ns: "kube-system", name: "target", .. });
        }
        var ops: cloud_controller::ApplyOp[>..] = [];
        let ok_plan = cloud_controller::objectset_plan(ow, existing, desired, ops);
        var got_target_act: i64 = -1;
        var foreign_kept = true;
        for op in ops {
            if op.name[..] == "target" { got_target_act = op.action; }
            if op.name[..] == "foreign-cm" && op.action != 0 { foreign_kept = false; }
        }
        let want_act: i64 = if in_d == 1 && in_e == 0 { 1 }
            else if in_d == 1 && in_e == 1 { 2 }
            else if in_d == 0 && in_e == 0 { -1 }
            else if hm == 1 && om == 1 && pf == 0 { 3 }
            else { 0 };
        law(n, true, ok_plan && got_target_act == want_act, foreign_kept); n += 1;
    } } } } } }

    // 336..351 (16): objectset_cm_doc & objectset_parse_list checks.
    for i in 8 {
        let doc = cloud_controller::objectset_cm_doc(
            ow, if i == 6 { "BAD_NS" } else { "kube-system" }, if i == 7 { "BAD" } else { "cm-a" },
            "k", "v", if i % 2 == 1 { "12" } else { "" }, i == 2 || i == 3,
        );
        let want = i < 6;
        let post = if want {
            find(doc, ow.hash) >= 0
                && (find(doc, "\"objectset.rio.cattle.io/prune\":\"false\"") >= 0) == (i == 2 || i == 3)
                && (find(doc, "\"resourceVersion\":\"12\"") >= 0) == (i % 2 == 1)
        } else { doc.len == 0 };
        law(n, want, doc.len > 0, post); n += 1;
    }
    for i in 8 {
        let kind = if i == 4 { "SecretList" } else { "ConfigMapList" };
        let pf_lbl = if i == 1 { ",\"objectset.rio.cattle.io/prune\":\"false\"" } else { "" };
        let bad_item: u8[>..] = if i == 5 { "{\"metadata\":{\"namespace\":\"BAD\",\"name\":\"x\",\"uid\":\"u\",\"resourceVersion\":\"1\"}}" }
            else if i == 6 { "{\"metadata\":{\"namespace\":\"kube-system\",\"name\":\"cm1\"}}" }
            else { str("{\"metadata\":{\"namespace\":\"kube-system\",\"name\":\"cm1\",\"uid\":\"u1\",\"resourceVersion\":\"5\",\"labels\":{\"objectset.rio.cattle.io/hash\":\"", ow.hash, "\"", pf_lbl, "},\"annotations\":{\"objectset.rio.cattle.io/id\":\"", ow.set_id, "\",\"objectset.rio.cattle.io/owner-gvk\":\"", ow.owner_gvk, "\",\"objectset.rio.cattle.io/owner-name\":\"", ow.owner_name, "\",\"objectset.rio.cattle.io/owner-namespace\":\"", ow.owner_ns, "\"}}}") };
        let list_json: u8[>..] = if i == 7 { "not json" } else if i == 2 { "{\"apiVersion\":\"v1\",\"kind\":\"ConfigMapList\",\"items\":[]}" }
            else { str("{\"apiVersion\":\"v1\",\"kind\":\"", kind, "\",\"items\":[", bad_item, "]}") };
        var parsed: cloud_controller::ObjectItem[>..] = [];
        let ok = cloud_controller::objectset_parse_list(list_json, parsed);
        let want = i < 4;
        let post = if !want { parsed.len == 0 }
            else if i == 2 { parsed.len == 0 }
            else { parsed.len == 1 && parsed[0].prune_false == (i == 1) && cloud_controller::objectset_owned(ow, parsed[0]) };
        law(n, want, ok, post); n += 1;
    }

    // 352..383 (32): feature_gates_apply (locked protection, atomic rollback, duplicate/unknown/bad bool)
    for locked_i in 2 {
        for init_en in 2 {
            for target_en in 2 {
                for spec_kind in 4 {
                    var gs: cloud_controller::FeatureGate[>..] = [
                        cloud_controller::FeatureGate { name: "Alpha", enabled: init_en == 1, locked: locked_i == 1 },
                        cloud_controller::FeatureGate { name: "Beta", enabled: false, locked: false },
                    ];
                    let tv = if target_en == 1 { "true" } else { "false" };
                    let sp: u8[>..] = if spec_kind == 0 { str("Alpha=", tv) }
                        else if spec_kind == 1 { str("Beta=true,Alpha=", tv) }
                        else if spec_kind == 2 { str("Alpha=", tv, ",Alpha=", tv) }
                        else { str("Unknown=", tv) };
                    let ok = cloud_controller::feature_gates_apply(sp[..], gs);
                    let flip_locked = locked_i == 1 && init_en != target_en;
                    let want = (spec_kind == 0 || spec_kind == 1) && !flip_locked;
                    let post = if ok {
                        gs[0].enabled == (target_en == 1) && gs[1].enabled == (spec_kind == 1)
                    } else {
                        gs[0].enabled == (init_en == 1) && !gs[1].enabled
                    };
                    law(n, want, ok, post); n += 1;
                }
            }
        }
    }

    // 384..415 (32): psa_admit across 4 levels (privileged/baseline/restricted/invalid) x 8 pod postures
    for lvl in 4 {
        for priv_i in 2 {
            for nonroot_i in 2 {
                for esc_i in 2 {
                    let pod = cloud_controller::PodSecSpec {
                        host_network:    false,
                        host_pid:        false,
                        privileged:      priv_i == 1,
                        run_as_non_root: nonroot_i == 1,
                        allow_priv_esc:  esc_i == 1,
                        read_only_root:  true,
                    };
                    let lv = if lvl == 3 { -1 } else { lvl as i32 };
                    let ok = cloud_controller::psa_admit(lv, pod);
                    let want = if lvl == 0 { true }
                        else if lvl == 1 { priv_i == 0 }
                        else if lvl == 2 { priv_i == 0 && nonroot_i == 1 && esc_i == 0 }
                        else { false };
                    law(n, want, ok, true); n += 1;
                }
            }
        }
    }
}
