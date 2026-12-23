# RattleXML

RattleXML 是以 Rattle 寫成的 XML 工具庫，使用 AnTT 描述與驗證核心函式。長期目標是讓 RattleRuby 在執行 Rails 時能使用 Nokogiri 相容介面。

目前提供 `xml::escape_text` 和同名命令列工具，將原始文字轉成可以放在 XML 元素內的字元資料。另有選用的 [RattleRuby 載入相容層](compat/lib/nokogiri.rb)，讓 Rails 能載入部分 Action View 助手。尚未實作 XML 或 HTML 解析器、DOM 與 HTML 清理功能。

## 在本機執行

將 `rattle-xml` 與 [Rattle](https://github.com/RattleNative/rattle) 放在同一層，先依照 Rattle 的[建置說明](https://github.com/RattleNative/rattle/blob/main/rattle/README.md#building-from-source)準備好 `../rattle/rattle/build/rattle`。本專案用 x86-64 Linux 測試。

```sh
./check.sh
printf '%s' '紅茶 & 牛奶 <3' | ./bazel-bin/cli/escape_text
```

預期輸出為 `紅茶 &amp; 牛奶 &lt;3`。工具從標準輸入逐段讀取，沒有額外的換行。建置腳本優先使用 `BAZEL` 指定的程式，接著尋找 `../rattle/rattle/build/bazel` 或 PATH 中的 `bazel`。

如果本機的 Ruby 已安裝 Nokogiri，還可以執行下列相容性測試。它將輸出包在根元素裡，交給 Nokogiri 嚴格解析，確認只產生文字節點且文字和輸入相同。

```sh
ruby tests/nokogiri.rb
```

若使用與 RattleRuby 相同的 mise 環境，可執行 `mise exec ruby@3.4.13 -- ruby tests/nokogiri.rb`。

## 轉義規則

依 [XML 1.0 §2.4](https://www.w3.org/TR/xml/#syntax) 和 [§2.11](https://www.w3.org/TR/xml/#sec-line-ends) 處理元素內的原始文字。

| 輸入 | 輸出 | 用途 |
| --- | --- | --- |
| `&` | `&amp;` | 保留字面值，即使輸入是 `&amp;` |
| `<` | `&lt;` | 保留小於符號 |
| `>` | `&gt;` | 防止形成 `]]>` |
| CR | `&#13;` | 保留 XML 讀取時會被正規化的換行字元 |

其餘位元組原樣保留，包含引號、LF 及 UTF-8 多位元組字元。呼叫者須提供符合 [XML 1.0 字元範圍](https://www.w3.org/TR/xml/#charsets)的 UTF-8。這個函式不檢查字元合法性，不能用於屬性值、CDATA 區段或 HTML 清理。

[程式與合約](xml/src/lib.rt)規定輸出必須等於 [AnTT 規格](xml/specs/Lib.antt)所定義的位元組序列。[迴圈不變量](xml/proofs/Invariants.antt)將已寫出的前綴和剩餘輸入的轉義結果連接起來。[分段性質](xml/proofs/Lib.antt)證明在任意位元組位置切分輸入，兩段各自轉義再串接的結果都和一次處理相同。命令列的輸入輸出與 Nokogiri 的解析行為由測試檢查。

## 在 RattleRuby 載入 Rails 文字助手

執行 RattleRuby 時將 `-I /path/to/rattle-xml/compat/lib` 放在 gems 的載入路徑之前。這個目錄只供 RattleRuby 選用，CRuby 測試仍使用原版 Nokogiri。無須修改 Rails、Loofah 或其他已安裝的 gems。

`compat/lib/nokogiri.rb` 用 Ruby 定義 Loofah 載入時要繼承的文件與片段類別，並回報沒有 Gumbo 和 libxml2。這一層尚未連接 Rattle 的 XML 轉義核心，沒有 AnTT 證明。**不可依賴它清理 HTML**。需要解析非空文件時，`sanitize`、`strip_tags`、`strip_links` 和預設的 `simple_format` 會拋出 `NotImplementedError`。

### 重跑驗收

需要旁邊的 RattleRuby 原始碼、已建置的 `rattleruby.openssl` 和 RattleRuby 的 Rails 測試用 gems。本機使用 CRuby 3.4.13、Rails 8.1.4.1、Loofah 2.25.3、rails-html-sanitizer 1.7.2 和 Nokogiri 1.19.7。可用 `RAILS_RUBY` 和 `RATTLERUBY` 指定執行檔。

```sh
(cd ../rattle/rattle && build/bazel build //examples/rattleruby:rattleruby.openssl)
./check-rails.sh
./check-rails.sh --require-full-boot
```

[驗收腳本](tests/rails/check.rb)在暫存目錄以同一份 RattleRuby 執行檔測試兩次，唯一的載入差異是加入 `compat/lib`。參考結果由 CRuby 執行原版 gems 取得。測試沿用 RattleRuby 的其他相容層與單執行緒 Map 預載修正。

| 案例 | 未加入 | 加入後 |
| --- | --- | --- |
| [TextApp](tests/rails/text_app.rb) | 載入 TextHelper 時缺少原生擴充 | 55 個初始化工作全部完成，輸出逐行符合 CRuby |
| RattleRuby 的 `rails/app.rb` | 完成 110/116，缺少 `nokogiri/nokogiri` | 完成 110/116，接著編譯 `active_model_helper.rb` 時停在 `super : error_wrapping(super)` |

TextApp 使用原版 Action View 的文字助手，直接呼叫應用註冊的 Rack endpoint，檢查 200 與 404 回應。這個測試不經過 Rails 路由、中介層或資料庫。另有 [10 個拒絕測試](tests/rails/reject.rb)，逐一確認未支援的呼叫會拋出預期的例外。

一般模式允許完整應用停在表列的已知語法錯誤，並印出 `PENDING`。其他非預期結果會讓測試失敗。`--require-full-boot` 要求完整應用也能完成初始化並回傳與 CRuby 相同的兩筆 SQLite 查詢結果，目前會回傳狀態碼 1。

## 後續工作

1. 在 RattleRuby 處理 Action View 使用的 Ruby 語法，持續用完整應用追蹤進度。
2. 為 RattleXML 建立字元驗證、詞法分析和 DOM 的獨立規格，分別測試 XML 嚴格解析與 HTML 片段的錯誤復原。
3. 使用 CRuby 與 Nokogiri 比對節點、序列化和 Rails 的清理結果。
