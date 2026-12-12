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
}
