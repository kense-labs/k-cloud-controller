# k-cloud-controller

K0984 · 状态协调循环 · **v0.2.0** · K `>=0.8.5` · [MIT](LICENSE) · [生态目录](https://github.com/kense-labs/kense/tree/main/ecosystem)

对 helm.cattle.io/v1 HelmChart 做单次协调，提供面向 lasso 的有界工作队列与 Finalizer 生命周期判定、面向 wrangler/v3 的 ObjectSet SHA-1 归属哈希与多对象增改删计划，并新增面向 k8s.io/kubernetes 的 FeatureGate 开关解析（锁定门控保护与原子应用）与 PodSecurity Admission（privileged/baseline/restricted）准入判定。

## 架构与安装

根门面 [`cloud_controller.k`](cloud_controller.k) 暴露公开类型与 API，核心实现隔离在 [`internal/`](internal/) 目录。

在消费项目运行以下命令安装并锁定兼容版本，随后在源码中 `import cloud_controller;`：

```sh
k add kense-labs/k-cloud-controller --version "^0.2.0"
k lock
k audit
```

## 本地验证与版本演进

[实现](cloud_controller.k) · [端到端测试](tests/e2e.k) · [形式化验证与反例](verification/README.md) · [变更日志](CHANGELOG.md)

```sh
k task ci
# 或分步执行：
k install --locked --offline
k test --locked --offline
k verify
k build --locked --offline
k publish --dry-run
```

验证域：保留原 352 项 HelmChart、WorkQueue、Finalizer 与 ObjectSet 判据，新增 32 项 FeatureGate 覆写与锁定保护判据及 32 项 PodSecurity 准入判据，共 416 项。

[设计](DESIGN.md)、[接口草案](API.md)与[验收规划](ACCEPTANCE.md)保留立项约定；版本演进遵循 [SemVer 2.0.0](https://github.com/kense-labs/kense/blob/main/ecosystem/VERSIONING.md)。
