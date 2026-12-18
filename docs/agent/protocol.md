# C ABI 与核心协议（Protocol v2）

公开头文件：`packages/meowo_core/native/include/meowo_core.h`。其余 C++ 符号不属于稳定 ABI。

## 1. C ABI

```c
const char* meowo_core_version(void);                 // "1.0.0-alpha.9"，静态字符串
uint64_t meowo_workspace_open(const char* root, char** error);
uint64_t meowo_workspace_open_ex(const char* root, int acquire_lock, char** error);
void meowo_workspace_close(uint64_t handle);
char* meowo_invoke(uint64_t handle, const char* request, char** error);
void meowo_free(char* ptr);
```

- `acquire_lock=1`：尝试 `flock` 独占锁；拿不到锁时**不失败**，以只读模式打开（`workspace_info.readOnly=true`）。`acquire_lock=0`：后台 worker，不加锁，允许写但跳过启动维护。
- 失败返回 0/NULL，`*error` 为 malloc 分配的 UTF-8 JSON：`{"code":"stable_code","message":"human fallback"}`，调用方用 `meowo_free` 释放。
- 成功 `meowo_invoke` 返回 malloc 分配的 JSON 对象字符串；句柄无效返回 `invalid_handle`；未知操作 `unknown_op`；空请求 `bad_request`。

## 2. 通用约定

- 所有 op 请求为 `{"op":"...", ...}`。ID 为 1–64 位 `[A-Za-z0-9_-]`（实际使用 UUIDv7）；非法 ID 返回 `bad_request`。
- 路径均为 UTF-8 文件系统路径；目标目录必须存在（`extract_asset` 会创建 target 父目录；`export_document` 不创建不存在的 target 父目录）。
- 只读工作区允许的 op：`workspace_info`, `list_documents`, `search`, `open_document`, `get_page`, `list_folders`, `get_setting`, `asset_info`, `list_assets`, `extract_asset`, `export_document`, `statistics`, `probe_book`, `render_book_pages_svg`, `export_pdf`；其余返回 `workspace_read_only`。

### 主要错误码

`bad_request`、`unknown_op`、`invalid_handle`、`workspace_open_failed`、`workspace_read_only`、`workspace_format_unsupported`、`workspace_unavailable`、`workspace_archive_failed`、`storage_failed`、`storage_open_failed`、`storage_export_failed`、`document_not_found`、`page_not_found`、`invalid_document_format`、`legacy_document_format`、`unsupported_document_version`、`invalid_order`、`page_limit`、`invalid_structure`、`layer_limit`、`book_source_immutable`、`folder_not_found`、`folder_depth_limit`、`asset_not_found`、`asset_invalid`、`asset_too_large`、`asset_protected`、`asset_in_use`、`asset_corrupt`、`asset_read_failed`、`asset_write_failed`、`file_not_found`、`file_unreadable`、`file_too_large`、`file_write_failed`、`target_exists`、`target_directory_missing`、`book_open_failed`、`book_password_required`、`book_password_invalid`、`book_import_failed`、`not_a_book`、`vector_unavailable`、`pdf_export_failed`、`no_pages`、`out_of_memory`、`internal_error`。

## 3. 工作区与资料库

| op | 请求 | 返回 |
|---|---|---|
| `workspace_info` | — | `{root, version, schema:2, documentSchema:2, readOnly, documentCount, legacyBackup?}` |
| `list_documents` | `{trash?:bool, favorites?:bool, folderId?, query?, sort?:"updated"\|"created"\|"title"}` | `{items:[DocumentSummary]}` |
| `search` | `{query}` | `{items:[...]}`（非回收站；子串匹配标题/缓存搜索文本） |
| `create_document` | `{title, kind:"paged"\|"infinite", paper?:{preset?,landscape?,background?}, folderId?}` | `{document: DocumentMeta, pages:[PageSummary]}` |
| `open_document` | `{id}` | `{document, pages}`（更新 `last_opened`） |
| `get_page` | `{documentId, pageId?}` 或 `{documentId, pageIndex}` | `Page`（含 `layers[].elements[]`、`body`） |
| `save_document` | 见 format.md §2.4 | `{updatedAt}` |
| `rename_document` | `{id, title}` | `{id, title, updatedAt}` |
| `toggle_favorite` | `{id}` | `{id, favorite}` |
| `move_document` | `{id, folderId?}`（空=未分类） | `{id, folderId}` |
| `delete_document` / `restore_document` | `{id}` | `{id, deleted/restored}` |
| `purge_document` | `{id}` | `{id, purged}` |
| `bulk_document_action` | `{ids:[...], action:"favorite"\|"unfavorite"\|"trash"\|"restore"\|"move", folderId?}` | `{updated}` |
| `bulk_purge_documents` | `{ids:[...]}` | `{ids:[...]}` |
| `empty_trash` | — | `{ids:[...], count}` |
| `list_folders` | — | `{items:[{id,name,parentId,createdAt}]}` |
| `create_folder` | `{name, parentId?}` | `{id,name,parentId,createdAt}`（最多 3 层） |
| `rename_folder` | `{id, name}` | `{id, name}` |
| `delete_folder` | `{id}` | `{id, deleted}`（文档移未分类，子文件夹提升） |
| `get_setting` | `{key}` | `{key, value:string\|null}` |
| `set_setting` | `{key, value:string\|null}`（null 删除） | `{key, value}` |
| `statistics` | — | `{documents, trash}` |
| `export_document` | `{id, targetPath, overwrite?:bool}` | `{path, size}` |

`DocumentSummary`：`{id,title,kind,createdAt,updatedAt,folderId,favorite,deletedAt,lastOpened,pageCount,bookFormat,author}`。  
`DocumentMeta`：`{id,title,kind,createdAt,updatedAt,paper,brushes,book}`。  
`PageSummary`：`{id,index,width,height,background,isNotePage,sourceIndex,sourceAssetId,hasBody}`。  
`Page`：`{id,index,width,height,background,isNotePage,sourceIndex,sourceAssetId,body,layers:[{id,index,name,visible,locked,opacity,elements:[...]}]}`。

## 4. 资产

| op | 请求 | 返回 |
|---|---|---|
| `add_asset_file` | `{documentId, sourcePath, name?, mime?, kind?:"image"\|"attachment"}` | `{id,name,mime,kind,size}`（从文件流式写入，512 MiB 上限） |
| `asset_info` | `{documentId, assetId}` | `{id,name,mime,kind,size}` |
| `list_assets` | `{documentId}` | `{assets:[{id,name,mime,kind,size,referenced,referenceCount,references:[{pageIndex?,type,elementId?,layerId?}]}]}`（排除 book_source/book_page） |
| `extract_asset` | `{documentId, assetId, targetPath}` | `{path, size, mime}`（流式写入；覆盖 target） |
| `delete_asset` | `{documentId, assetId}` | `{id, deleted}`；内部资产 `asset_protected`；被引用 `asset_in_use` |

`add_asset_file` 与 `extract_asset` 均不通过 JSON/base64 传输文件内容。

## 5. 书籍 / Markdown

| op | 请求 | 返回 |
|---|---|---|
| `probe_book` | `{sourcePath, password?}` | `{pageCount, encrypted, needsPassword:false, title, author, format}`；密码错误/缺失分别 `book_password_invalid`/`book_password_required` |
| `import_book` | `{sourcePath, password?, title?, progressPath?}` | `{id, title, pages, engine:"mupdf", version}`；进度文件 phase `rendering`→`saving`→`done` |
| `import_markdown` | `{sourcePath, title?}` | `{id, title, pages:1}`（≤8 MiB，写入 A4 页面正文） |
| `render_book_pages_svg` | `{documentId, pageIndexes:[1..8 个源页索引]}` | `{pages:[{index,width,height,svg}], failures:[{index,error}]}`；仅 `format=pdf && vector=svg` 且源 ≤128 MiB，否则 `vector_unavailable` |
| `export_pdf` | `{documentId, targetPath, pageIndexes?, overlayDir?, progressPath?, cancelPath?, overwrite?:bool, region?:{x,y,width,height}}` | `{ok, cancelled, exportedPages:[1-based 文档页码], vectorPages:[源矢量页], fallbackPages:[{pageNumber,reason,detail}], warnings:[...], outputBytes}` |

`export_pdf` 行为：
- `pageIndexes` 省略=全部页；空数组 `no_pages`；重复/越界 `bad_request`；目标已存在且 `overwrite!=true` → `target_exists`。
- 叠加层文件按 `overlayDir/overlay-<pageIndex>.png` 查找；含文本/图片/附件但缺失时在 `warnings` 报告；书页源页无栅格内容时不需要叠加层。
- 源页矢量条件：书籍源为未加密 PDF、`vector=svg`、源大小 ≤128 MiB；否则源页回退存储的 PNG，`fallbackPages.reason` 为 `large_source_raster` / `encrypted_pdf` / `epub_fixed_page` / `source_stream_failed` / `missing_source_index` / `vector_render_failed` / `missing_page_bitmap` 等。
- 普通书页/笔记页始终走“叠加层（含纸张背景）+ 矢量笔迹”路径（不进入 `fallbackPages`）；源页矢量导出在失败时逐页回退 PNG。
- `region`：用于无限画布裁剪导出（页面尺寸取 region，笔迹坐标按 region 原点平移）。
- `progressPath` 文件 JSON：`{phase:"exporting"|"saving"|"done"|"cancelled", completed, total, pageNumber}`；`cancelPath` 文件存在即协作取消，取消不产生/不覆盖目标。
- 输出 PDF 为压平静态文件：无注释/表单，源页文字转为轮廓（无文本层）；笔迹/荧光笔为 PDF 路径；叠加层为 PNG。

## 6. 后台 worker 约定

Dart 慢操作（`import_book`, `import_markdown`, `probe_book`, `render_book_pages_svg`, `export_pdf`, `add_asset_file`, `export_document`）在 `Isolate.run` 中：
```
MeowoCore.open(root, acquireLock: false) → call(op, args) → close()
```
返回值必须是可跨 isolate 传输的普通 Map/List/primitive；错误包装为 `{ok:false, code, message}` 后主线程抛出 `MeowoException`。worker 打开工作区时跳过 `reconcile_catalog` 与 `cleanup_import_artifacts`；不参与 UI 生命周期。UI 侧导入期间通过 180 ms 轮询进度文件显示进度。

## 7. 进度文件与临时文件

- 进度文件通过临时文件 + rename 原子替换（导入进度为核心直接截断写，读取端忽略解析失败；PDF 导出进度用 `.tmp` + rename）。
- 导入源资产大小在写入前检查；页面 PNG 逐页提交到隐藏临时文档；进程崩溃残留的 `documents/.*` 与 `.import/` 在下次可写工作区启动时清理。
- 导出临时目标与源 PDF 临时提取使用唯一后缀/临时目录，在结束、取消或异常路径清理。
