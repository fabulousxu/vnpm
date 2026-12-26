# 发布来源证明夹具

[tuf-js 1.0.0 的公开归档](https://registry.npmjs.org/tuf-js/-/tuf-js-1.0.0.tgz)共 26,570 字节，原样保留。[MIT 许可](LICENSE)与归档内 `package/LICENSE` 逐字节相同。

固定 npm 提交 `7acc37758c66bd6c7fb04d80e21b61c2e886a71a` 已包含 `test/fixtures/sigstore/valid-tuf-js-attestations.json`。其中仅有一份 SLSA 证明，声明的包名是 `pkg:npm/tuf-js@1.0.0`。测试要求归档字节的 SHA-512 与该声明和下列固定值一致。

```text
d5dc6c4301120f30022634dd607438c09d5ffe87fb8c02d629f2441d205651007fe544c9531f525ba1875e9e266752af7414490a91a3b2ca0f1468b886fc3cfc
```

[离线对照](../../../scripts/check_attestation_files.py)仅把归档用作输入字节。测试不安装、导入或执行归档中的程序，命令显式关闭脚本。两套命令只能访问各自测试中的同一个回环端口，测试后比对本地接收的完整请求。发行包不携带这个夹具。
