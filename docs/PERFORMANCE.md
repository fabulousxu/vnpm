
# Linux 本机性能回归

在 vnpm 根目录运行 `python3 scripts/benchmark.py --samples 9`。需要可用的 Linux 用户与网络命名空间、/usr/bin/cc、Python 3、Node、Lean 和支持清理文件缓存的磁盘文件系统。程序报告中位值、范围和峰值，保留 `.lake/build/benchmark/<运行目录>/` 中的环境、逐次读数、stdout、stderr 及原始缓存行。完整性与比较失败会终止基准。

## P11.10a 优化前基线

2026-12-21，Linux 6.18.52-lrpc-ept、x86-64、ext4、CPU 亲和性可见 96 个逻辑处理器、Node v24.21.0、Lean 4.37.1。上游 Git 对象见[测试地图](UPSTREAM.md)。所测原生文件 SHA-256 为 `f8ff11993f36d99136638fe513ef000bf2c4a77a18c3946d708566521e66dfff`。同机同时在跑兼容回归，未锁定频率或独占磁盘。下表每格是 9 次样本的中位数。

| 场景 | npm 耗时 ms | vnpm 耗时 ms | npm 峰值 RSS MiB | vnpm 峰值 RSS MiB |
| --- | ---: | ---: | ---: | ---: |
| 私有文件冷启动 `--version` | 2012.66 | 339.44 | 53.02 | 16.94 |
| 私有文件冷启动 `prefix` | 2174.70 | 308.42 | 53.62 | 17.13 |
| 热缓存 `--version` | 97.30 | 9.19 | 59.57 | 18.12 |
| 热缓存 `prefix` | 109.56 | 7.75 | 59.54 | 18.19 |
| 热缓存 `ls --all --json --package-lock-only` | 665.95 | 288.22 | 118.99 | 36.77 |
| 热缓存 `ls --all --json` | 957.22 | 471.41 | 153.41 | 38.77 |
| 热缓存 `ci`，128 个本地包 | 617.62 | 2017.96 | 115.57 | 43.51 |

## 口径

- [运行器](../scripts/benchmark.py)将两套工具和 Node 复制到专用目录，只允许回环网络。原版以 `node --no-global-search-paths bin/npm-cli.js` 启动，vnpm 用 Lake 构建的原生 CLI。未计入外层 JS 兼容转发器。环境禁用更新通知、调试文件、网络和 Node 编译缓存。每次调用新建进程并复原相同项目，轮流交换两者先后顺序。每项热测先各预热一次。
- 仅冷启动在每次测量前针对独立、无链接的工具文件副本执行 `fsync` 和 `POSIX_FADV_DONTNEED`，用 `mincore` 逐页检查。初测每次验证 39,008 页。系统库、目录元数据与硬件缓存未清除，也没有清理系统页缓存。tmpfs 不能满足这项测量的前提。
- [测量程序](../scripts/measure.c)用单调时钟从 fork 前量到 wait4 完成，记录退出码或信号、用户和内核时间、页错误与 Linux ru_maxrss。这个数字反映所等待的进程及其已回收子进程的最高单进程峰值，不累加并发进程。用小型测量程序隔离 Python 的内存高水位。
- 大图来自上游 `smoke-tests/test/fixtures/large-install` 的原始清单与锁文件，除根外有 1,306 个条目。磁盘样本另外按条目生成 package.json，未下载或执行这些第三方包。两种查询均输出 434,655 字节，与真正下载这些包的冒烟测试分别记录。
- `ci --no-fund --ignore-scripts --no-audit --json` 使用 128 个确定性本地 tgz，逐包声明 SHA-512，双方设 `UV_THREADPOOL_SIZE=1`。还检查清理旧包和安装每个文件。计时外比较退出码、原始流和完整文件树，缓存时间行按现有回归检查后比较。默认差分保留大图以及 1、32、128 和 256 包检查，不把机器速度作为通过标准。
- 单独对这组 ci 执行进程跟踪，初测 vnpm 启动 512 个 openssl、128 个 gzip、1 个 node 和 1 个 getconf。跟踪工具不参与表中计时。

## P11.10b 进程内计算摘要

同一台机器，原生文件 SHA-256 为 `15e20d3a0133a6a7ce97edee7d23e18fa9c5cb17f0fde8618086171433e9243e`。同一套七项任务各跑 9 对。最直接受影响的 128 包 ci，vnpm 耗时中位数为 305.73 ms，范围 283.78 至 347.45 ms，峰值 RSS 中位数为 43.51 MiB。同期 npm 为 637.22 ms，范围 598.54 至 664.85 ms，110.98 MiB。单独跟踪 vnpm，仍有 128 个 gzip、1 个 node、1 个 getconf，未创建 openssl 子进程。

- [EVP 接口](../native/digest.c)经绝对路径加载系统 OpenSSL 3，共享只读的函数入口。检测到[列出的调用方配置](../Vnpm/Runtime/Digest.lean)时沿用不继承环境的独立进程。两种后端出错都会中止。
- [三个定理](../Vnpm/Proofs/Integrity.lean)证明 Lean 检查所接收的原始结果、字节数与当前六种算法间的关系。OpenSSL 算法实现、系统动态加载器与 C 接口属于信任边界。保留 753 组 ssri 对照，新增 162 组环境对照，另用并发任务比较空输入、二进制及 1 MiB 数据的两种实现，覆盖截断和过长结果。
