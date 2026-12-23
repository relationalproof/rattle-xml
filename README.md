# RattleXML

XML 1.0 text validation, escaping, reference decoding and tag scanning with attribute normalization in Rattle, with AnTT proofs for the library and streaming Linux CLI. The optional RattleRuby adapter only supports loading selected Rails helpers. HTML sanitization is unavailable.

RattleXML 是以 Rattle 寫成的 XML 工具庫，使用 AnTT 描述與驗證核心函式。長期目標是讓 RattleRuby 在執行 Rails 時能使用 Nokogiri 相容介面。

目前支援 XML 1.0 元素內的文字驗證、轉義、單一參照解碼，以及名稱、標籤和屬性的掃描。命令列工具 `escape_text` 只做轉義。另有選用的 [RattleRuby 載入相容層](compat/lib/nokogiri.rb)，讓 Rails 能載入部分 Action View 助手。尚未實作完整 XML 或 HTML 文件解析器、DOM 與 HTML 清理功能。

## 在本機執行

將 `rattle-xml` 與 [Rattle](https://github.com/RattleNative/rattle) 放在同一層，先依照 Rattle 的[建置說明](https://github.com/RattleNative/rattle/blob/main/rattle/README.md#building-from-source)準備好 `../rattle/rattle/build/rattle`。本專案用 x86-64 Linux、Bazel 9.3.1 和 Python 3 測試。可重現的 Rattle 原始碼版本為 [e3dac16cc](https://github.com/RattleNative/rattle/tree/e3dac16ccf1e5d5c568347de5b41387f3382b0d9)。編譯器與這份原始碼的 Linux 模型必須一致。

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

## 函式庫介面

在 Rattle 目標的 `deps` 加入 `//xml`。以下函式接受位元組切片或 Unicode 碼位。

| 函式 | 用途 |
| --- | --- |
| `xml::try_escape_text` | 先檢查整段原始文字。成功回傳 `Ok(Vec<u8>)`，否則回傳 `Err(usize)`，指出第一個錯誤位元組序列的起點。 |
| `xml::invalid_offset` | 僅做驗證，合法時回傳 `None`。偏移量從 0 起算，單位為位元組。 |
| `xml::is_xml_char` | 判斷 `u32` 是否符合 [XML 1.0 字元範圍](https://www.w3.org/TR/xml/#charsets)。 |
| `xml::escape_text` | 直接轉義。呼叫端已確認輸入合法時，可以分段處理。 |
| `xml::decode_char_ref` | 解碼一個完整的[十進位或十六進位字元參照](https://www.w3.org/TR/xml/#sec-references)，回傳 `Option<char>`。 |
| `xml::decode_reference` | 另支援[五個預定義實體](https://www.w3.org/TR/xml/#sec-predefined-ent)，包含 `&amp;`、`&lt;`、`&gt;`、`&quot;` 和 `&apos;`。 |

```rattle
assert!(xml::invalid_offset("中文".as_bytes()).is_none());
assert!(xml::invalid_offset("中文\x00".as_bytes()) == Some(6));
assert!(xml::decode_reference(b"&#x4E2D;") == Some('中'));
assert!(xml::decode_reference(b"&amp;") == Some('&'));
assert!(xml::decode_reference(b"&nbsp;").is_none());
```

驗證器會拒絕截斷的 UTF-8 序列。多段輸入應先組合完整字元再驗證。解碼器要求輸入恰好是一個帶分號的參照，遇到非法碼位、未知名稱或多餘內容時回傳 `None`。不讀取 DTD，不存取外部資源，也不做遞迴展開。

### 逐個讀取標籤

`xml::split_tag` 從第一個位元組開始讀取一個[無屬性的 XML 標籤](https://www.w3.org/TR/xml/#sec-starttags)。成功時回傳種類、名稱和剩餘輸入。兩個切片都直接借用原始資料。用原輸入長度減去剩餘長度即為這次讀取的位元組數。

```rattle
let input = "<茶 /><水>".as_bytes();
let Some((xml::TagKind::Empty, name, rest)) = xml::split_tag(input) else { panic!() };
assert!(name == "茶".as_bytes());
assert!(rest == "<水>".as_bytes());
assert!(input.len() - rest.len() == 7);
```

| 輸入開頭 | 結果 |
| --- | --- |
| `<茶>` | `TagKind::Start` |
| `</茶 >` | `TagKind::End` |
| `<茶/>` 或 `<茶 />` | `TagKind::Empty` |
| `<茶`、`<1/>`、`<茶 id="1">` 或文字 | `None` |

`None` 同時涵蓋輸入不完整、格式錯誤和未支援的語法。掃描器只看當前標籤，不配對開始與結束標籤，也不驗證後面的資料。完整文件驗證仍需解析器。

`xml::is_name_start` 和 `xml::is_name_char` 對應 [XML 1.0 名稱規則](https://www.w3.org/TR/xml/#sec-common-syn)。`xml::split_name` 回傳最長名稱和剩餘輸入，遇到無法解碼的 UTF-8 時停在該序列之前。若開頭沒有名稱，就回傳空名稱與原輸入。名稱允許冒號，目前未檢查命名空間。

### 讀取帶屬性的標籤

`xml::split_tag_with_attributes` 同時支援有屬性與無屬性的標籤。它回傳標籤種類、借用的標籤名稱、依原始順序排列的屬性，以及借用的剩餘輸入。屬性型別 `xml::Attributes` 是 `Vec<(Vec<u8>, Vec<u8>)>`，每一對分別存放名稱和正規化後的值。

```rattle
let input = "<茶 id='1' 產地=\"台灣 &amp; 日本\"/>尾".as_bytes();
let Some((xml::TagKind::Empty, name, attrs, rest)) =
    xml::split_tag_with_attributes(input) else { panic!() };
assert!(name == "茶".as_bytes() && rest == "尾".as_bytes());
assert!(attrs.len() == 2);
assert!(attrs[0].0.as_slice() == b"id" && attrs[0].1.as_slice() == b"1");
assert!(attrs[1].0.as_slice() == "產地".as_bytes());
assert!(attrs[1].1.as_slice() == "台灣 & 日本".as_bytes());
```

`xml::split_attribute` 從屬性名稱的第一個位元組開始讀取一組 `Name = AttValue`，回傳借用的名稱、正規化後的值與剩餘輸入。它接受單引號或雙引號，允許等號兩側有 XML 空白，讀到配對的引號就停止。屬性之間的空白與名稱重複問題由 `split_tag_with_attributes` 檢查。

- 依照 [XML 1.0 屬性值正規化規則](https://www.w3.org/TR/xml/#AVNormalize)，在沒有 DTD 的情況下按 CDATA 屬性處理。原文中的 Tab、LF、CR 各轉成一個空格，CRLF 合併成一個空格。`&#9;`、`&#10;` 和 `&#13;` 則保留所指的字元。
- 支援十進位、十六進位參照及五種預定義實體，只解碼一次。無效 UTF-8、XML 禁用字元、未轉義的 `<`、未知實體或缺少結尾引號都會被拒絕。
- [開始標籤和空元素標籤](https://www.w3.org/TR/xml/#sec-starttags)中的每個屬性前都要有 XML 空白。結束標籤不能有屬性。名稱逐位元組比較，區分大小寫，尚未解析命名空間。逐一檢查先前的名稱，最壞情況下名稱比較次數隨屬性數量呈平方成長。

## 形式化驗證與測試

```sh
# 需要相同版本的 Rattle 原始碼與編譯器，以及安裝了 Nokogiri 的 Ruby
./verify.sh
# 使用 mise 時也可以執行
mise exec ruby@3.4.13 -- ./verify.sh
```

[驗證腳本](verify.sh)執行 Rattle 的證明檢查與單元測試，並逐位元組比對測試使用的 CLI 和 Rattle 產生的 `.verdict`。下列性質適用於任意輸入位元組串，證明以 Rattle [信任模型](https://github.com/RattleNative/rattle/blob/e3dac16ccf1e5d5c568347de5b41387f3382b0d9/rattle/docs/THREAT_MODEL.md)為前提。

| 範圍 | 已證明的性質 |
| --- | --- |
| [核心函式](xml/src/lib.rt) | 所有非測試函式均標記 `#[total]`，輸出符合 AnTT 規格。 |
| [輸入驗證](xml/proofs/Lib.antt) | 錯誤位置之前的位元組形成合法字串，從該位置開始無法讀出合法 XML 字元。檢查成功時，原文和轉義輸出都符合 XML 字元規則。 |
| [參照解碼](xml/specs/Lib.antt) | 數值累積不溢位，結果符合參照規格。[來回驗證](xml/proofs/Properties.antt)涵蓋轉義器會產生的每一種參照。 |
| [名稱與標籤](xml/proofs/Names.antt) | 名稱與剩餘資料可拼回輸入，下一個字元無法再接到名稱上。名稱切分和標籤結果各自唯一。每次成功讀取標籤後，剩餘位元組數嚴格減少。 |
| [屬性解析](xml/proofs/Attributes.antt) | 成功回傳的屬性名稱兩兩不同。屬性值符合正規化規格，成功讀取屬性或標籤時，剩餘位元組數嚴格減少。 |
| [結果唯一性](xml/proofs/Determinism.antt) | 對同一輸入，單一屬性、屬性清單與帶屬性的標籤規格都至多允許一個結果，包含拒絕輸入的情況。 |
| [分段與長度](xml/specs/Lib.antt) | 任意切分後再串接等於一次轉義。長度為 n 的輸入，輸出介於 n 和 5n 位元組。 |
| [語法與可逆性](xml/proofs/Properties.antt) | 輸出不含原始小於號、大於號或 CR，每個 `&` 都開始一個完整的指定參照。規格中的左逆函式能還原原文，因此不同輸入不會得到相同輸出。 |
| [CLI 系統呼叫](cli/specs/Lib.antt) | 寫出的資料是已讀資料轉義後的前綴，最多還有 40,960 位元組待寫。退出碼 0 表示讀至 EOF 且完整輸出，退出碼 1 對應讀寫失敗。 |
| [CLI 證明](cli/proofs/Lib.antt) | 包含短寫入與錯誤處理。[入口合約檢查](cli/proofs/Guarantee.antt)固定 `main` 的保證。 |

CLI 可以等待輸入。證明沒有承諾執行時間、記憶體用量或排除資源耗盡。規格中的還原函式只用於證明，外部解析器與 Ruby 程式不在 AnTT 證明範圍內。

| 測試 | 覆蓋範圍 |
| --- | --- |
| [Rattle 單元測試](xml/src/tests.rt) | 28 個案例，涵蓋 UTF-8 錯誤、首錯位置、實體、標籤邊界、屬性正規化與重複名稱。遍歷 1,114,112 個 Unicode 碼位，逐一測試名稱規則和十進位、十六進位參照。 |
| [串流測試](tests/stream.py) | 所有 65,536 種位元組配對、8 KiB 和 16 KiB 邊界、讀取目錄與寫入 `/dev/full` 的失敗路徑。 |
| [Nokogiri 互通測試](tests/nokogiri.rb) | 6 個範例和 XML 1.0 允許的全部 1,112,033 個字元值，分批嚴格解析並逐一比對文字。 |
| [標籤互通測試](tests/tags.rb) | 用 Nokogiri Reader 讀取 16 份文件，逐一比對 50 個標籤事件的種類、名稱和順序、19 組屬性的名稱與值，確認讀完整份輸入。另比對 8 份格式錯誤文件的拒絕結果。 |
| [證明反向測試](tests/mutations.py) | 在暫存套件中分別改壞字元範圍、偏移量、轉義結果、參照進位、實體替換、轉義表、退出碼和左逆函式。另改壞名稱上限、首字元狀態、空白判定與兩種標籤的辨識。屬性測試涵蓋空白替換、CRLF、引號、等號與兩種名稱比較錯誤。19 項都必須在指定位置被拒絕。 |

## 轉義規則

依 [XML 1.0 §2.4](https://www.w3.org/TR/xml/#syntax) 和 [§2.11](https://www.w3.org/TR/xml/#sec-line-ends) 處理元素內的原始文字。

| 輸入 | 輸出 | 用途 |
| --- | --- | --- |
| `&` | `&amp;` | 保留字面值，即使輸入是 `&amp;` |
| `<` | `&lt;` | 保留小於符號 |
| `>` | `&gt;` | 防止形成 `]]>` |
| CR | `&#13;` | 保留 XML 讀取時會被正規化的換行字元 |

其餘位元組原樣保留，包含引號、LF 及 UTF-8 多位元組字元。`escape_text` 和同名 CLI 由呼叫者確保輸入合法。需要檢查時請用 `try_escape_text`。兩種轉義介面都不適用於屬性值、CDATA 區段或 HTML 清理。

[程式與合約](xml/src/lib.rt)規定輸出必須等於 [AnTT 規格](xml/specs/Lib.antt)所定義的位元組序列。[迴圈不變量](xml/proofs/Invariants.antt)將已寫出的前綴和剩餘輸入的轉義結果連接起來。[分段性質](xml/specs/Lib.antt)證明在任意位元組位置切分輸入，兩段各自轉義再串接的結果都和一次處理相同。命令列的輸入輸出與 Nokogiri 的解析行為由測試檢查。

## 在 RattleRuby 載入 Rails 文字助手

執行 RattleRuby 時將 `-I /path/to/rattle-xml/compat/lib` 放在 gems 的載入路徑之前。這個目錄只供 RattleRuby 選用，CRuby 測試仍使用原版 Nokogiri。無須修改 Rails、Loofah 或其他已安裝的 gems。

`compat/lib/nokogiri.rb` 用 Ruby 定義 Loofah 載入時要繼承的文件與片段類別，並回報沒有 Gumbo 和 libxml2。這一層尚未連接 Rattle 的 XML 轉義核心，沒有 AnTT 證明。**不可依賴它清理 HTML**。需要解析非空文件時，`sanitize`、`strip_tags`、`strip_links` 和預設的 `simple_format` 會拋出 `NotImplementedError`。

### 重跑驗收

此選用測試依賴尚未包含在上述公開 Rattle 版本的 `rattle/examples/rattleruby`。需要旁邊的 RattleRuby 原始碼、已建置的 `rattleruby.openssl` 和 RattleRuby 的 Rails 測試用 gems。本機使用 CRuby 3.4.13、Rails 8.1.4.1、Loofah 2.25.3、rails-html-sanitizer 1.7.2 和 Nokogiri 1.19.7。可用 `RAILS_RUBY` 和 `RATTLERUBY` 指定執行檔。

```sh
(cd ../rattle/rattle && build/bazel build //examples/rattleruby:rattleruby.openssl)
./check-rails.sh
./check-rails.sh --require-full-boot
```

[驗收腳本](tests/rails/check.rb)在暫存目錄以同一份 RattleRuby 執行檔測試兩次，唯一的載入差異是加入 `compat/lib`。參考結果由 CRuby 執行原版 gems 取得。測試沿用 RattleRuby 的其他相容層與單執行緒 Map 預載修正。

| 案例 | 未加入 | 加入後 |
| --- | --- | --- |
| [TextApp](tests/rails/text_app.rb) | 載入 TextHelper 時缺少原生擴充 | 55 個初始化工作全部完成，輸出逐行符合 CRuby |
| RattleRuby 的 `rails/app.rb` | 完成 110/116，缺少 `nokogiri/nokogiri` | 完成 110/116，進入 `finisher_hook` 後遇到下列已知錯誤之一 |

TextApp 使用原版 Action View 的文字助手，直接呼叫應用註冊的 Rack endpoint，檢查 200 與 404 回應。這個測試不經過 Rails 路由、中介層或資料庫。另有 [10 個拒絕測試](tests/rails/reject.rb)，逐一確認未支援的呼叫會拋出預期的例外。

不同 RattleRuby 版本的停止位置會變動。較早的版本停在 `active_model_helper.rb` 的 `super : error_wrapping(super)`。後來的版本能繼續載入，停在 `date_helper.rb` 第 111 行的 `return … ? … : … unless …`。

最近一次執行在同一個初始化工作遇到 `undefined method 'encode!'`。[獨立測試](tests/rails/encode.rb)不載入 Rails 或本專案的相容層，先確認無參數的 `String#encode!` 可用，再設定 `Encoding.default_internal = Encoding::UTF_8` 重現錯誤。只有獨立測試也符合這個結果時，驗收腳本才會辨識此狀態。

一般模式僅在初始化紀錄符合預期且命中上述已知錯誤之一時印出 `PENDING`。其他非預期結果會讓測試失敗。`--require-full-boot` 要求完整應用也能完成初始化並回傳與 CRuby 相同的兩筆 SQLite 查詢結果，目前會回傳狀態碼 1。

## 後續工作

1. 以獨立測試追蹤 RattleRuby 的字串編碼行為，並以完整應用驗收 Rails 啟動流程。
2. 加入文字、註解與 CDATA 的辨識，再建立標籤配對和 DOM 的規格。
3. 使用 CRuby 與 Nokogiri 比對節點、序列化和 Rails 的清理結果。

## 授權

[Apache License 2.0](LICENSE)。命令列讀寫合約與證明改寫自 Rattle 的 `cat` 範例，詳見 [NOTICE](NOTICE)。
