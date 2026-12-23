# RattleXML

A Rattle scanner, document checker, DOM parser and element query engine for a subset of XML 1.0 encoded in UTF-8, with AnTT proofs for the library and streaming Linux CLI. RattleRuby can opt into a read-only subset of the Nokogiri XML API. A separate load shim supports selected Rails helpers. HTML sanitization is unavailable.

RattleXML 是以 Rattle 寫成的 XML 工具庫，使用 AnTT 描述與驗證核心函式。長期目標是讓 RattleRuby 在執行 Rails 時能使用 Nokogiri 相容介面。

目前支援 XML 1.0 元素內的文字驗證、轉義、單一參照解碼，以及標籤、屬性、文字、CDATA、註解和處理指令的掃描。可檢查支援範圍內的整份文件，或建立 DOM 供 Rattle 和 RattleRuby 讀取及查詢。命令列工具 `escape_text` 只做轉義。另有選用的 [RattleRuby 載入相容層](compat/lib/nokogiri.rb)，讓 Rails 能載入部分 Action View 助手。尚未支援完整 XML 規格、HTML 解析與清理。

## 在本機執行

將 `rattle-xml` 與 [Rattle](https://github.com/RattleNative/rattle) 放在同一層，先依照 Rattle 的[建置說明](https://github.com/RattleNative/rattle/blob/main/rattle/README.md#building-from-source)準備好 `../rattle/rattle/build/rattle`。本專案用 x86-64 Linux、Bazel 9.3.1 和 Python 3 測試。可重現的 Rattle 原始碼版本為 [7c0765227](https://github.com/RattleNative/rattle/tree/7c0765227a32f948c446ee9b950e872c74937faf)。編譯器與這份原始碼的 Linux 模型必須一致。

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

GitHub Actions 會在 x86-64 Linux 上取出同一份 Rattle 原始碼，下載並核對 [v0.4.0-preview](https://github.com/RattleNative/rattle/releases/tag/v0.4.0-preview) 的 Linux 編譯器發行檔，再執行 `./verify.sh`。該腳本會檢查證明、比對 `escape_text` 與 `.verdict`，並跑 Nokogiri 互通測試與突變測試。若發行檔缺失或校驗失敗，工作流程會直接失敗，不會改為略過證明。該預編譯器需要 x86-64-v3（AVX2）。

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

`None` 同時涵蓋輸入不完整、格式錯誤和未支援的語法。掃描器只看當前標籤，不配對開始與結束標籤，也不驗證後面的資料。檢查整份文件時請用 `xml::is_document`。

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

### 元素內容與文件檢查

`xml::split_content` 從輸入開頭讀取一段文字、一個 CDATA 區段或一則註解。成功時回傳種類、去掉分隔符號的內容和剩餘輸入。若輸入為空、以元素標籤開頭或內容不合法，回傳 `None`。

| 種類 | 讀取規則 |
| --- | --- |
| `ContentKind::Text` | 讀到下一個 `<` 或輸入結尾，解碼字元參照與五種預定義實體。拒絕原文中的 `]]>`。 |
| `ContentKind::CData` | 從 `<![CDATA[` 讀到第一個 `]]>`，保留內部的 `<`、`&` 與參照拼法。 |
| `ContentKind::Comment` | 從 `<!--` 開始，第一個 `--` 後必須緊接 `>`。不展開參照。 |

三種內容都檢查 UTF-8 和 XML 字元，依照 [XML 1.0 §2.11](https://www.w3.org/TR/xml/#sec-line-ends) 將原文中的 CRLF 或 CR 轉成 LF。文字中的 `&#13;` 仍解碼為 CR。[CDATA](https://www.w3.org/TR/xml/#sec-cdata-sect) 和[註解](https://www.w3.org/TR/xml/#sec-comments)裡的 `&#13;` 則保留原文。

```rattle
let input = "茶 &amp; 水<![CDATA[&amp;]]></杯>".as_bytes();
let Some((xml::ContentKind::Text, text, rest)) = xml::split_content(input) else { panic!() };
assert!(text.as_slice() == "茶 & 水".as_bytes());
let Some((xml::ContentKind::CData, data, end)) = xml::split_content(rest) else { panic!() };
assert!(data.as_slice() == b"&amp;" && end == "</杯>".as_bytes());
```

`xml::is_document` 檢查整份 UTF-8 輸入是否符合本專案支援的 XML 子集。文件須有且僅有一個根元素，起訖標籤名稱必須逐位元組配對。根元素前後允許 XML 空白、註解和處理指令。每次成功讀取都會消耗輸入，使用堆疊追蹤未關閉的元素，無須遞迴或建立 DOM。

```rattle
assert!(xml::is_document("<!--單據--><單 id='1'><茶/>水 &amp; 冰</單>".as_bytes()));
assert!(!xml::is_document(b"<a><b></a></b>"));
assert!(!xml::is_document(b"<a/><b/>"));
```

此介面只回傳布林值。遇到 DTD 會回傳 `false`。名稱允許冒號，但不解析命名空間或檢查前綴綁定。檢查時仍會配置屬性、內容和元素名稱所需的記憶體。

### 文件開頭與處理指令

輸入最前面可以有一個 UTF-8 BOM，緊接著可以有一份 [XML 宣告](https://www.w3.org/TR/xml/#sec-prolog-dtd)。宣告前不能有空白或註解。宣告必須從 `version="1.0"` 開始，接著可依序指定 `encoding` 和 `standalone`。編碼限 `UTF-8`，大小寫不限。`standalone` 限 `yes` 或 `no`。支援兩種引號與等號兩側的 XML 空白，宣告值不展開參照。

`xml::split_instruction` 從第一個位元組讀取一個[處理指令](https://www.w3.org/TR/xml/#sec-pi)，回傳目標名稱、資料與剩餘輸入。目標必須是 XML 名稱。剛好等於 `xml` 的所有大小寫組合都保留給宣告，`xml-stylesheet` 仍然合法。資料前的分隔空白會被移除，尾端空白保留。資料讀至第一個 `?>`，檢查 UTF-8 與 XML 字元並正規化換行，不展開參照，也不執行指令。

```rattle
let input = b"<?xml version='1.0' encoding='UTF-8'?><?go x?><r/>";
assert!(xml::is_document(input));
let Some((target, data, rest)) = xml::split_instruction(b"<?go  &amp; ?><r/>") else { panic!() };
assert!(target == b"go" && data.as_slice() == b"&amp; " && rest == b"<r/>");
```

### 文件錯誤位置

`xml::document_error_offset` 驗證整份文件，成功回傳 `None`。`xml::try_parse_dom` 同時建立 DOM，成功回傳 `Ok(nodes)`。失敗時前者回傳 `Some(i)`，後者回傳 `Err(i)`。兩者使用相同的解析步驟。

`i` 從原始輸入的第 0 個位元組起算，包含 BOM 和宣告。它指向第一個無法解析的單位開頭，例如錯配的結束標籤、含錯誤參照的整段文字或不合法的宣告。若到結尾才發現缺少根元素或尚有未關閉的元素，`i` 等於輸入的位元組長度。

```rattle
assert!(xml::document_error_offset("<茶>水</冰>".as_bytes()) == Some(8));
assert!(xml::document_error_offset(b"<a>text &missing;</a>") == Some(3));
let Err(i) = xml::try_parse_dom(b"<a>") else { panic!() };
assert!(i == 3);
```

### 建立 DOM

`xml::parse_dom` 和 `xml::is_document` 使用同一套文件規則。解析整份文件成功才回傳 `Some(nodes)`，失敗時回傳 `None`，不會提供部分結果。

```rattle
let Some(nodes) = xml::parse_dom(b"<r><a/>text</r>") else { panic!() };
assert!(nodes.len() == 3 && nodes[0].1.is_none());
assert!(nodes[1].1 == Some(0) && nodes[2].1 == Some(0));
assert!(nodes[2].2.as_slice() == b"text");
```

`xml::Nodes` 按文件出現順序保存節點，每筆為 `(NodeKind, Option<usize>, Vec<u8>, Attributes)`。

- `Element` 的資料是元素名稱，屬性依輸入順序保存。`TextNode`、`CDataNode`、`CommentNode` 的資料是內容，屬性清單為空。
- `NodeKind::ProcessingInstruction(target)` 持有目標名稱，資料欄存放指令內容，屬性清單為空。因為目標使用 `Vec<u8>`，`NodeKind` 不再實作 `Copy`。可用 `&nodes[i].0` 借用目標。
- 父元素索引從 0 起算。根元素、根外註解與根外處理指令的父節點是文件，以 `None` 表示。文件本身、BOM、XML 宣告、根外空白和結束標籤不佔用索引。
- 解析器會保留所有節點。只需判斷文件是否有效時可用 `xml::is_document` 節省記憶體。

### 在 Rattle 查詢元素

`xml::select(&nodes, context, &steps)` 接受 `parse_dom` 建立的節點、起點和一系列 `xml::QueryStep`，依文件順序回傳不重複的元素索引。`None` 從文件開始，`Some(i)` 從第 i 個節點下方開始。空路徑不會選取任何節點。

每一步使用 `(deep, name, filters)`。`deep` 為 `true` 時搜尋所有後代，`false` 時只搜尋直接子元素。空名稱代表萬用字元。每一個篩選條件都必須成立，條件格式為 `(屬性名, AttrOp, 比對值)`。`Present` 只要求有該屬性，`Equal` 比對完整值，`Word` 在以 XML 空白分隔的詞中尋找完整相符的詞。

```rattle
let Some(rows) = xml::parse_dom(b"<r><a class='red hot'/><a class='redder'/></r>") else { panic!() };
let mut filters = Vec::new();
filters.push((Vec::from(b"class"), xml::AttrOp::Word, Vec::from(b"red")));
let steps = [(true, Vec::from(b"a"), filters)];
let hits = xml::select(&rows, None, &steps);
assert!(hits.len() == 1 && hits[0] == 1);
```

每一步按順序掃描全部節點一次，利用父索引判斷搜尋範圍。即使多個祖先符合前一步，同一個後代仍只會出現一次。暫存空間隨節點數線性成長。比對屬性的額外成本取決於條件數、屬性數量及字串長度。

## 在 RattleRuby 讀取 XML

這是選用功能。需要同層 Rattle 專案中的 `rattle/examples/rattleruby` 原始碼，前述公開版本 `7c0765227` 尚未包含它。[建置腳本](build-rattleruby.py)在暫存副本加入 [VM 介面](integration/rattle_xml.rt)，將 `//xml` 直接連結到 `build/rattleruby-xml`。原本的 RattleRuby 原始碼和執行檔不會改動。

```sh
# 只建置可執行檔時用 ./build-rattleruby.py
# 建置並用已安裝 Nokogiri 的 CRuby 做比對
mise exec ruby@3.4.13 -- ./check-dom.sh
./build/rattleruby-xml -I "$PWD/compat/lib" <<'RB'
require "rattle_xml"
doc = Nokogiri.XML("<茶 id='1'>水<b>冰</b><!--略--></茶>")
puts doc.root["id"]
puts doc.root.text
RB
```

範例依序輸出 `1` 和 `水冰`。用 `require "rattle_xml"` 或 `-r rattle_xml` 啟用[唯讀介面](compat/lib/rattle_xml.rb)。只載入 `nokogiri` 時，仍沿用下方 Rails 載入相容層的行為。

- `RattleXML.parse`、`Nokogiri.XML`、`Nokogiri::XML.parse` 和 `Nokogiri::XML::Document.parse` 都只接受一個 UTF-8 字串。格式錯誤或超出支援範圍會拋出 `Nokogiri::XML::SyntaxError`，訊息包含上述錯誤位元組位置。不提供錯誤修復、額外參數或設定區塊。
- 可讀取 `root`、`parent`、`document`、`children`、`element_children`、`name`、`type`、`keys` 和 `node["id"]`。`children` 是凍結的 Ruby 陣列，沒有 Nokogiri `NodeSet` 的查詢功能。
- 元素和文件的 `text` 與 `content` 依序串接後代文字與 CDATA，略過註解與處理指令。處理指令節點支援 `processing_instruction?`、`name` 和 `content`。尚無序列化、片段解析或 HTML 清理。

### 使用 CSS 與 XPath 子集

```ruby
require "rattle_xml"
doc = Nokogiri.XML("<menu><tea id='1' class='hot'>紅茶</tea><tea id='2'>綠茶</tea></menu>")
puts doc.css("menu > tea").map { |tea| tea["id"] }.join(",")  # 1,2
puts doc.at_css("tea.hot").text                              # 紅茶
puts doc.root.xpath("./tea[@id]").size                       # 2
puts doc.at_xpath("//tea[@id='2']").text                     # 綠茶
```

| 查詢 | 支援的寫法 |
| --- | --- |
| CSS | `tea`、`*`、`#one`、`.hot`、`tea.hot[lang='zh']`、`[id]`、`menu tea`、`menu > tea` |
| XPath | `/menu/tea`、`//tea`、`tea`、`./tea`、`.//tea`、`*`、`tea[@id]`、`tea[@id="2"]` |

`css` 從目前節點下方找後代。XPath 的 `/` 和 `//` 從文件開始，`./`、`.//` 和不帶前綴的路徑從目前節點開始。名稱與屬性值區分大小寫。屬性值比對的是解析後的字串。查詢只適用於不使用命名空間的 XML，無法解析前綴或套用預設命名空間。

`css` 和 `xpath` 回傳唯讀 `Nokogiri::XML::NodeSet`，可用 `each`、`map`、`[]`、`size`、`first`、`last`、`empty?` 和 `text`。`at_css` 和 `at_xpath` 回傳第一個符合的原始節點，找不到時回傳 `nil`。每次查詢會從已解析的資料複製元素名稱和屬性供核心比對。即使只取第一筆，目前仍會計算整份結果。

每次限傳一個字串。尚未支援 CSS 群組、跳脫、虛擬類別、XPath 位置條件、函式、聯集與回傳屬性節點。無法解析的查詢會拋出 `Nokogiri::CSS::SyntaxError` 或 `Nokogiri::XML::XPath::SyntaxError`，不會執行已讀取的部分路徑。

[驗收腳本](tests/dom/check.rb)在 CRuby／Nokogiri 和 RattleRuby 上執行同一份程式，比對 5 份文件的 35 個節點，另比對 [58 組查詢](tests/dom/query.rb)、第一筆結果及節點身分。256 層巢狀元素測試涵蓋文字讀取和重疊祖先。RattleRuby 還會測試 15 個錯誤位置、26 個拒絕查詢、未支援的操作和節點凍結。這組測試獨立於 `./verify.sh`。AnTT 證明涵蓋 Rattle XML 核心，CSS 和 XPath 字串編譯、VM 轉換與 Ruby 介面目前由測試檢查。

## 形式化驗證與測試

```sh
# 需要相同版本的 Rattle 原始碼與編譯器，以及安裝了 Nokogiri 的 Ruby
./verify.sh
# 使用 mise 時也可以執行
mise exec ruby@3.4.13 -- ./verify.sh
```

[驗證腳本](verify.sh)執行 Rattle 的證明檢查與單元測試，並逐位元組比對測試使用的 CLI 和 Rattle 產生的 `.verdict`。下列性質適用於任意輸入位元組串，證明以 Rattle [信任模型](https://github.com/RattleNative/rattle/blob/7c0765227a32f948c446ee9b950e872c74937faf/rattle/docs/THREAT_MODEL.md)為前提。

| 範圍 | 已證明的性質 |
| --- | --- |
| [核心函式](xml/src/lib.rt) | 所有非測試函式均標記 `#[total]`，輸出符合 AnTT 規格。 |
| [輸入驗證](xml/proofs/Lib.antt) | 錯誤位置之前的位元組形成合法字串，從該位置開始無法讀出合法 XML 字元。檢查成功時，原文和轉義輸出都符合 XML 字元規則。 |
| [參照解碼](xml/specs/Lib.antt) | 數值累積不溢位，結果符合參照規格。[來回驗證](xml/proofs/Properties.antt)涵蓋轉義器會產生的每一種參照。 |
| [名稱與標籤](xml/proofs/Names.antt) | 名稱與剩餘資料可拼回輸入，下一個字元無法再接到名稱上。名稱切分和標籤結果各自唯一。每次成功讀取標籤後，剩餘位元組數嚴格減少。 |
| [屬性解析](xml/proofs/Attributes.antt) | 成功回傳的屬性名稱兩兩不同。屬性值符合正規化規格，成功讀取屬性或標籤時，剩餘位元組數嚴格減少。 |
| [文件結構](xml/proofs/Document.antt) | 每一步消耗輸入。只有和最內層元素同名的結束標籤能移除該名稱，錯配會失敗。到達輸入結尾時必須已讀到根元素且堆疊為空。 |
| [DOM 建立](xml/proofs/Dom.antt) | 回傳節點時文件必須通過檢查，節點序列符合各步驟的輸出規格。回傳 `None` 時文件規格判定為拒絕。 |
| [父節點索引](xml/proofs/Parents.antt) | 每個存在的父索引都指向先前的元素節點。沿父索引回溯時索引嚴格遞減，不會形成循環。 |
| [文件錯誤位置](xml/proofs/Dom.antt) | 失敗位置在輸入長度範圍內。到達該位置之前的每一步都成功，當前步驟被拒絕或在結尾缺少完整根元素。 |
| [結果唯一性](xml/proofs/Determinism.antt) | 對同一輸入，單一屬性、屬性清單、標籤、內容、處理指令與文件規格都至多允許一個結果。拒絕文件時，錯誤位置也唯一。 |
| [元素查詢](xml/proofs/Query.antt) | 對每條已編譯路徑，索引出現在結果中若且唯若對應節點符合 [AnTT 路徑求值規格](xml/specs/Lib.antt)。所有結果都是範圍內的元素索引，且嚴格遞增。 |
| [分段與長度](xml/specs/Lib.antt) | 任意切分後再串接等於一次轉義。長度為 n 的輸入，輸出介於 n 和 5n 位元組。 |
| [語法與可逆性](xml/proofs/Properties.antt) | 輸出不含原始小於號、大於號或 CR，每個 `&` 都開始一個完整的指定參照。規格中的左逆函式能還原原文，因此不同輸入不會得到相同輸出。 |
| [CLI 系統呼叫](cli/specs/Lib.antt) | 寫出的資料是已讀資料轉義後的前綴，最多還有 40,960 位元組待寫。退出碼 0 表示讀至 EOF 且完整輸出，退出碼 1 對應讀寫失敗，包含成功但寫入 0 位元組。 |
| [CLI 證明](cli/proofs/Lib.antt) | 包含短寫入、寫入 0 位元組與錯誤處理。[入口合約檢查](cli/proofs/Guarantee.antt)固定 `main` 的保證。 |

CLI 可以等待輸入。證明沒有承諾執行時間、記憶體用量或排除資源耗盡。規格中的還原函式只用於證明，外部解析器與 Ruby 程式不在 AnTT 證明範圍內。

| 測試 | 覆蓋範圍 |
| --- | --- |
| [Rattle 單元測試](xml/src/tests.rt) | 49 個案例，涵蓋 UTF-8 錯誤、首錯位置、實體、屬性、混合內容、宣告、處理指令、文件結構、DOM 與查詢，包含 4,096 層巢狀元素。遍歷 1,114,112 個 Unicode 碼位，逐一測試名稱規則和十進位、十六進位參照。 |
| [串流測試](tests/stream.py) | 所有 65,536 種位元組配對、8 KiB 和 16 KiB 邊界、讀取目錄與寫入 `/dev/full` 的失敗路徑。 |
| [Nokogiri 互通測試](tests/nokogiri.rb) | 6 個範例和 XML 1.0 允許的全部 1,112,033 個字元值，分批嚴格解析並逐一比對文字。 |
| [標籤互通測試](tests/tags.rb) | 用 Nokogiri Reader 讀取 16 份文件，逐一比對 50 個標籤事件的種類、名稱和順序、19 組屬性的名稱與值，確認讀完整份輸入。另比對 8 份格式錯誤文件的拒絕結果。 |
| [內容與文件互通測試](tests/tags.rb) | 與 Nokogiri DOM 比對 12 個內容節點。以兩套各 8 種符號（含空字串）組合 8,192 組長度為 4 的序列，逐組比對 `is_document`、`document_error_offset`、`parse_dom` 與 Nokogiri 嚴格模式的接受或拒絕結果。Nokogiri 1.19.7 的 Reader 對 CDATA 保留原始 CRLF，故此處用 DOM 檢查換行。 |
| [查詢互通測試](tests/tags.rb) | 用 4 個起點和兩步路徑組合成 144 個案例，逐筆比對 Nokogiri XPath 的完整結果與順序。無須安裝 RattleRuby。 |
| [證明反向測試](tests/mutations.py) | 在暫存套件中分別改壞字元範圍、偏移量、轉義結果、參照進位、實體替換、轉義表、退出碼和左逆函式。另改壞名稱上限、首字元狀態、空白判定與兩種標籤的辨識。屬性測試涵蓋空白替換、CRLF、引號、等號與兩種名稱比較錯誤。另含 7 項內容和文件錯誤，以及 4 項 DOM 錯誤（父索引、遺漏屬性、CDATA 種類、遺漏父節點）。另測 8 項 BOM、宣告、處理指令和錯誤位置的變更。新增 8 項查詢錯誤，涵蓋索引、屬性、起點與搜尋範圍。46 項都必須在指定位置被拒絕。 |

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

`compat/lib/nokogiri.rb` 用 Ruby 定義 Loofah 載入時要繼承的文件與片段類別，並回報沒有 Gumbo 和 libxml2。Rails 驗收使用 `rattleruby.openssl`，沒有載入 `rattle_xml`。這一層沒有 AnTT 證明。**不可依賴它清理 HTML**。需要解析非空文件時，`sanitize`、`strip_tags`、`strip_links` 和預設的 `simple_format` 會拋出 `NotImplementedError`。

### 重跑驗收

此選用測試依賴尚未包含在上述公開 Rattle 版本的 `rattle/examples/rattleruby`。需要旁邊的 RattleRuby 原始碼（含 `rails/activated_gems.rb` 和 `rails/routed_json.rb`）、已建置的 `rattleruby.openssl` 和 RattleRuby 的 Rails 測試用 gems。本機使用 CRuby 3.4.13、Rails 8.1.4.1、Loofah 2.25.3、rails-html-sanitizer 1.7.2 和 Nokogiri 1.19.7。可用 `RAILS_RUBY` 和 `RATTLERUBY` 指定執行檔。

```sh
(cd ../rattle/rattle && build/bazel build //examples/rattleruby:rattleruby.openssl)
./check-rails.sh
./check-rails.sh --require-full-boot
```

[驗收腳本](tests/rails/check.rb)在暫存目錄以同一份 RattleRuby 執行檔進行對照測試，兩組的載入差異是加入 `compat/lib`。參考結果由 CRuby 執行原版 gems 取得。測試沿用 RattleRuby 的其他相容層與單執行緒 Map 預載修正。

| 案例 | 未加入 | 加入後 |
| --- | --- | --- |
| [TextApp](tests/rails/text_app.rb) | 載入 TextHelper 時缺少原生擴充 | 55 個初始化工作全部完成，輸出逐行符合 CRuby |
| RattleRuby 的 `rails/app.rb` | 完成 110/116，缺少 `nokogiri/nokogiri` | 完成 116/116，所有初始化紀錄符合 CRuby，之後停在 SQLite 載入 |

TextApp 使用原版 Action View 的文字助手，直接呼叫應用註冊的 Rack endpoint，檢查 200 與 404 回應。這個測試不經過 Rails 路由、中介層或資料庫。另有 [10 個拒絕測試](tests/rails/reject.rb)，逐一確認未支援的呼叫會拋出預期的例外。

一般模式要求 ProbeApp 的 116 個初始化工作逐行符合 CRuby，並另外執行 RattleRuby 的 `rails/routed_json.rb`。這個應用經過 Rails 路由和控制器，三次請求的狀態碼依序為 200、404、200，回應內容也必須相同。此路由測試不使用資料庫。

目前 ProbeApp 在初始化完成後無法啟用 sqlite3 gem。驗收腳本另外記錄 CRuby 啟用的 gem 版本，使用 RattleRuby 的 `rails/activated_gems.rb` 重跑，確認已通過版本檢查並停在缺少 `sqlite3/sqlite3_native`。一般模式將上述已知 SQLite 錯誤列為 `PENDING`。其他未預期的失敗或退回 110 個初始化工作的舊狀態都會讓測試失敗。

`--require-full-boot` 要求原始載入設定下的完整應用也回傳與 CRuby 相同的兩筆 SQLite 查詢結果，目前會回傳狀態碼 1。

## 後續工作

1. 將查詢字串編譯納入形式化驗證，並減少重複查詢時的資料複製。
2. 加入 XML 序列化與來回驗證，並以 CRuby 和 Nokogiri 比對結果。
3. 在 RattleRuby 支援 SQLite 後重跑嚴格驗收。

## 授權

[Apache License 2.0](LICENSE)。命令列讀寫合約與證明改寫自 Rattle 的 `cat` 範例，詳見 [NOTICE](NOTICE)。
