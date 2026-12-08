# DeepSeek Harness 源码传输与校验

目标为 [TomGoh/deepseek-harness](https://github.com/TomGoh/deepseek-harness) 的 `master`。通过原仓库 Git HTTPS 取得浅层提交 `da0d9842537f4ce472691d53ad9467eaa5a0b0a8` 与树 `7af730822488501dfada892ac749a314c2ee5547`。WSL 的 7890 代理在 GitHub 归档测试中只有约 1.7–6.8 KB/s。编译机既有 HTTPS 代理从官方 codeload 取得 51,819,440 字节归档，约 6.5 MB/s。源为 [固定提交归档](https://codeload.github.com/TomGoh/deepseek-harness/tar.gz/da0d9842537f4ce472691d53ad9467eaa5a0b0a8)。

原始归档 SHA-256 为 `94185bb4d8d11c69bb7ffeffea4c9cbd9868c6f862d79dc5b08396500e883ad9`。校验每个成员的 Git blob SHA-1 与原始提交树一致，25,279 个路径无缺失、无额外项，包含 24,667 个不同 blob。三个 Windows `.cmd` 文件的归档采用 CRLF，转换为 LF 后逐个核对为原树精确 blob。Git checkout 按项目属性重新处理行尾。未使用归档中的文件名直接写入工作树。

编译机工作树为 `/data3/ago/dsh-transfer-scout.vTDRPj/verified`，完整检出后 `git fsck --full --strict` 成功，`git status --porcelain` 为空。生成的 blob pack 位于同目录的 `packs/`，包 ID 为 `a76c924c4b3fbe73de785cbfdced66faa361fcd5`。pack SHA-256 为 `87976e6c65bf2bda5e81105f84480e07d9e875ec36b337880448668d6b9a7da0`，索引 SHA-256 为 `6bc2ff43e0311d11aa4fc98c9bf107e1de4605d3c2ece6545fb9a29d030be370`。 [编译机验证日志](verify-and-pack.log)

准备含原始提交和树对象、尚未检出的浅层 Git 仓库副本后，在副本内运行以下命令。独立副本的 Git 对象库需要可写。

```bash
python3 restore-archive-blobs.py "$checkout" "$archive" "$blob_list"
git -C "$checkout" pack-objects --threads=3 --compression=4 --window=0 "$pack_directory/pack" <"$blob_list"
git -C "$checkout" reset --hard da0d9842537f4ce472691d53ad9467eaa5a0b0a8
git -C "$checkout" fsck --full --strict
test -z "$(git -C "$checkout" status --porcelain)"
```
