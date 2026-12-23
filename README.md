# RattleXML

RattleXML 是以 Rattle 寫成的 XML 工具庫，使用 AnTT 描述與驗證核心函式。長期目標是讓 RattleRuby 在執行 Rails 時能使用 Nokogiri 相容介面。

目前提供 `xml::escape_text` 和同名命令列工具，將原始文字轉成可以放在 XML 元素內的字元資料。尚未實作 XML 或 HTML 解析器、DOM、Nokogiri 相容層與 HTML 清理功能。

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

## Rails 相容性路線

1. 以 RattleRuby 的 `rails/app.rb` 做載入測試，記錄 Action View 經過 rails-html-sanitizer 和 Loofah 所需的 Nokogiri 介面。尚未支援的清理操作必須明確失敗。
2. 建立字元驗證、詞法分析和 DOM 的獨立規格。分別測試 XML 嚴格解析與 HTML 片段的錯誤復原。
3. 使用 CRuby 與 Nokogiri 比對節點、序列化和 Rails 的 `sanitize`、`strip_tags` 結果。將啟動相容性與清理行為分開驗收。
