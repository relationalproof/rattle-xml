# RattleXML

A general-purpose, formally verified XML 1.0 + Namespaces 1.0 (UTF-8) library written in Rattle, providing a scanner, streaming pull/event parser, document validator, DOM parser, serializer, Canonical XML 1.0 (C14N 1.0) and Exclusive Canonical XML 1.0 (xml-exc-c14n) renderers, namespace resolver, and element query engine with AnTT proofs, alongside verified Linux CLIs (`escape_text`, `xml_check`, `xml_c14n`, and `xml_exc_c14n`). Optional integration layers expose a read-only Nokogiri XML API subset for RattleRuby and a separate load shim for selected Rails helpers. HTML parsing and HTML sanitization are out of scope.

The core `//xml` crate has no Ruby or Nokogiri dependency: every non-test function is marked `#[total]` and proven against AnTT specifications covering XML 1.0 text and attribute validation and escaping, single-reference decoding, tag and attribute scanning, element content, prologs, processing instructions, chunked streaming pull/event parsing, full document validation, DOM construction, DOM serialization, W3C Canonical XML 1.0 (C14N 1.0), Exclusive Canonical XML 1.0 (xml-exc-c14n), XML Namespaces 1.0 resolution, and element queries (with and without namespaces). The `escape_text`, `xml_check`, `xml_c14n`, and `xml_exc_c14n` CLIs prove their Linux read/write syscall behavior end-to-end. Optional integration layers (`integration/`, `compat/lib/`) demonstrate embedding the verified core into RattleRuby as one concrete consumer, while Nokogiri (libxml2) also serves as an external differential-testing reference. Full XML 1.0 DTD support is not implemented.

## Running Locally

Place `rattle-xml` alongside [Rattle](https://github.com/RattleNative/rattle) and build `../rattle/rattle/build/rattle` following Rattle's [build instructions](https://github.com/RattleNative/rattle/blob/main/rattle/README.md#building-from-source). This project is tested on x86-64 Linux with Bazel 9.3.1 and Python 3. The reproducible Rattle source revision is [7c0765227](https://github.com/RattleNative/rattle/tree/7c0765227a32f948c446ee9b950e872c74937faf). The compiler and this source tree's Linux model must match.

```sh
./check.sh
printf '%s' 'café & milk <3' | ./bazel-bin/cli/escape_text
printf '%s' '<menu><tea id="1">green</tea></menu>' | ./bazel-bin/xml_check/xml_check
printf '%s' "<r b='2' a='1'/>" | ./bazel-bin/xml_c14n/xml_c14n
printf '%s' "<r xmlns:a='urn:a' xmlns:b='urn:b'><a:c/></r>" | ./bazel-bin/xml_exc_c14n/xml_exc_c14n
```

The first CLI (`escape_text`) prints `café &amp; milk &lt;3`, reading standard input in chunks without adding a trailing newline. The second CLI (`xml_check`) streams standard input in 8 KiB chunks through `xml::StreamParser` without buffering the whole document, making only `read(0, ...)` syscalls and exiting `0` for valid XML 1.0, `1` for invalid XML, or `2` on read error. The third and fourth CLIs (`xml_c14n` and `xml_exc_c14n`) read UTF-8 XML from standard input, canonicalize it in W3C Canonical XML 1.0 (`xml::canonicalize_xml`) or Exclusive Canonical XML 1.0 (`xml::canonicalize_exc_xml`), make only `read(0, ...)` and `write(1, ...)` syscalls, and exit `0` after writing the exact canonical output, `1` on invalid XML or namespace errors (with zero bytes written to stdout), or `2` on invalid flags (before any syscall), read/write error, or zero-byte write. `xml_c14n` also accepts `--with-comments` (`-c`), `--exclusive` (`-e`), and `--inclusive-prefix <prefix>` (`-p <prefix>`). Build scripts prefer the executable set in `BAZEL`, then fall back to `../rattle/rattle/build/bazel` or `bazel` on `PATH`.

If your local Ruby installation has Nokogiri, you can also run the compatibility test below. It wraps the escaped output in a root element, parses it strictly with Nokogiri, and verifies that it yields only a text node whose text matches the input.

```sh
ruby tests/nokogiri.rb
```

If you use the same mise environment as RattleRuby, run `mise exec ruby@3.4.13 -- ruby tests/nokogiri.rb`.

GitHub Actions checks out the same Rattle source revision on x86-64 Linux, downloads and verifies the [v0.4.0-preview](https://github.com/RattleNative/rattle/releases/tag/v0.4.0-preview) Linux compiler release asset, and runs core checks, `.verdict` comparisons, CLI smoke checks, Nokogiri interoperability tests, and 4 parallel proof mutation shards (`tests/mutations.py --shard I/4`, matching `./verify.sh` locally). If the release asset is missing or fails checksum verification, the workflow fails rather than skipping proofs. The prebuilt compiler requires x86-64-v3 (AVX2).

## Library API

Add `//xml` to `deps` on your Rattle target. The functions below accept byte slices or Unicode code points.

| Function | Purpose |
| --- | --- |
| `xml::try_escape_text` | Validates the entire raw text first. Returns `Ok(Vec<u8>)` on success, or `Err(usize)` with the starting byte offset of the first invalid byte sequence. |
| `xml::try_escape_attribute` | Validates raw text and escapes it for a double-quoted XML 1.0 attribute value, preserving literal Tab, LF, and CR. Returns `Err(usize)` on invalid input. |
| `xml::invalid_offset` | Validates only; returns `None` when valid. Offsets are 0-based in bytes. |
| `xml::is_xml_char` | Checks whether a `u32` falls within the [XML 1.0 character ranges](https://www.w3.org/TR/xml/#charsets). |
| `xml::escape_text` | Escapes element text directly. Callers that have already validated the input can process it in chunks. |
| `xml::escape_attribute` | Escapes a double-quoted attribute value directly (`&`, `<`, `>`, `"`, Tab, LF, CR). |
| `xml::is_valid_name` | Checks whether the entire byte slice is a single nonempty [XML 1.0 Name](https://www.w3.org/TR/xml/#sec-common-syn). |
| `xml::decode_char_ref` | Decodes a single complete [decimal or hexadecimal character reference](https://www.w3.org/TR/xml/#sec-references), returning `Option<char>`. |
| `xml::decode_reference` | Also supports the [five predefined entities](https://www.w3.org/TR/xml/#sec-predefined-ent): `&amp;`, `&lt;`, `&gt;`, `&quot;`, and `&apos;`. |

```rattle
assert!(xml::invalid_offset("café".as_bytes()).is_none());
assert!(xml::invalid_offset("café\x00".as_bytes()) == Some(5));
assert!(xml::decode_reference(b"&#xE9;") == Some('é'));
assert!(xml::decode_reference(b"&amp;") == Some('&'));
assert!(xml::decode_reference(b"&nbsp;").is_none());
```

The validator rejects truncated UTF-8 sequences. Multi-chunk input should be reassembled into complete characters before validation. The decoder requires the input to be exactly one semicolon-terminated reference, returning `None` on forbidden code points, unknown names, or extra data. It does not read DTDs, access external resources, or perform recursive expansion.

### Scanning Tags One at a Time

`xml::split_tag` reads a single [attribute-free XML tag](https://www.w3.org/TR/xml/#sec-starttags) starting from byte 0. On success it returns the kind, name, and remaining input. Both slices borrow directly from the original input. Subtracting the remaining length from the original input length gives the number of bytes consumed.

```rattle
let input = b"<tea /><cup>";
let Some((xml::TagKind::Empty, name, rest)) = xml::split_tag(input) else { panic!() };
assert!(name == b"tea");
assert!(rest == b"<cup>");
assert!(input.len() - rest.len() == 7);
```

| Leading input | Result |
| --- | --- |
| `<tea>` | `TagKind::Start` |
| `</tea >` | `TagKind::End` |
| `<tea/>` or `<tea />` | `TagKind::Empty` |
| `<tea`, `<1/>`, `<tea id="1">`, or text | `None` |

`None` covers incomplete input, malformed syntax, and unsupported constructs alike. The scanner inspects only the current tag; it does not match start and end tags or validate trailing data. Use `xml::is_document` to check a complete document.

`xml::is_name_start` and `xml::is_name_char` follow the [XML 1.0 Name rules](https://www.w3.org/TR/xml/#sec-common-syn). `xml::split_name` returns the longest leading name and the remaining input, stopping before undecodable UTF-8. If the input does not begin with a name, it returns an empty name and the original input. Colons are allowed in names; namespaces are not currently checked.

### Scanning Tags with Attributes

`xml::split_tag_with_attributes` handles tags both with and without attributes. It returns the tag kind, borrowed tag name, attributes in source order, and borrowed remaining input. `xml::Attributes` is `Vec<(Vec<u8>, Vec<u8>)>`, where each pair stores the attribute name and its normalized value.

```rattle
let input = "<tea id='1' origin=\"café &amp; bar\"/>tail".as_bytes();
let Some((xml::TagKind::Empty, name, attrs, rest)) =
    xml::split_tag_with_attributes(input) else { panic!() };
assert!(name == b"tea" && rest == b"tail");
assert!(attrs.len() == 2);
assert!(attrs[0].0.as_slice() == b"id" && attrs[0].1.as_slice() == b"1");
assert!(attrs[1].0.as_slice() == b"origin");
assert!(attrs[1].1.as_slice() == "café & bar".as_bytes());
```

`xml::split_attribute` reads a single `Name = AttValue` starting at the first byte of the attribute name, returning the borrowed name, normalized value, and remaining input. It accepts single or double quotes, allows XML whitespace around `=`, and stops at the matching closing quote. Whitespace between attributes and duplicate attribute names are checked by `split_tag_with_attributes`.

- Follows [XML 1.0 attribute-value normalization](https://www.w3.org/TR/xml/#AVNormalize) for CDATA attributes when no DTD is present. Literal Tab, LF, and CR each become a single space, and CRLF collapses to a single space. `&#9;`, `&#10;`, and `&#13;` preserve their referenced characters.
- Supports decimal and hexadecimal character references and the five predefined entities, decoded once. Invalid UTF-8, forbidden XML characters, unescaped `<`, unknown entities, or a missing closing quote are rejected.
- Every attribute in a [start tag or empty-element tag](https://www.w3.org/TR/xml/#sec-starttags) must be preceded by XML whitespace. End tags cannot have attributes. Names are compared byte-for-byte, case-sensitively, without namespace resolution. Duplicate checking compares each name against previous names, so worst-case comparisons grow quadratically with the number of attributes.

### Element Content and Document Validation

`xml::split_content` reads a text segment, a CDATA section, or a comment from the start of the input. On success it returns the kind, delimiter-stripped content, and remaining input. Returns `None` if the input is empty, starts with an element tag, or contains invalid content.

| Kind | Scanning rules |
| --- | --- |
| `ContentKind::Text` | Reads up to the next `<` or end of input, decoding character references and the five predefined entities. Rejects literal `]]>`. |
| `ContentKind::CData` | Reads from `<![CDATA[` to the first `]]>`, preserving inner `<`, `&`, and literal reference spellings. |
| `ContentKind::Comment` | Starts with `<!--`; the first `--` must be immediately followed by `>`. Does not expand references. |

All three content kinds validate UTF-8 and XML characters and normalize literal CRLF or CR to LF per [XML 1.0 §2.11](https://www.w3.org/TR/xml/#sec-line-ends). `&#13;` in text still decodes to CR, whereas `&#13;` in [CDATA](https://www.w3.org/TR/xml/#sec-cdata-sect) and [comments](https://www.w3.org/TR/xml/#sec-comments) is kept verbatim.

```rattle
let input = b"tea &amp; water<![CDATA[&amp;]]></cup>";
let Some((xml::ContentKind::Text, text, rest)) = xml::split_content(input) else { panic!() };
assert!(text.as_slice() == b"tea & water");
let Some((xml::ContentKind::CData, data, end)) = xml::split_content(rest) else { panic!() };
assert!(data.as_slice() == b"&amp;" && end == b"</cup>");
```

`xml::is_document` checks whether an entire UTF-8 input conforms to the supported XML subset. A document must have exactly one root element, and start/end tag names must match byte-for-byte. XML whitespace, comments, and processing instructions are allowed before and after the root element. Each successful step consumes input and tracks open elements on an explicit stack without recursion or building a DOM.

```rattle
assert!(xml::is_document(b"<!--order--><order id='1'><tea/>water &amp; ice</order>"));
assert!(!xml::is_document(b"<a><b></a></b>"));
assert!(!xml::is_document(b"<a/><b/>"));
```

This interface returns only a boolean. Documents containing a DTD return `false`. Colons are allowed in names, but namespaces are not resolved and prefix bindings are not checked. Checking still allocates memory for attributes, content, and element names.

### Prolog and Processing Instructions

The input may start with a UTF-8 BOM, immediately followed by an optional [XML declaration](https://www.w3.org/TR/xml/#sec-prolog-dtd). No whitespace or comments may precede the declaration. The declaration must start with `version="1.0"`, optionally followed in order by `encoding` and `standalone`. `encoding` is restricted to `UTF-8` (case-insensitive) and `standalone` to `yes` or `no`. Both quote styles and XML whitespace around `=` are supported; references are not expanded in declaration values.

`xml::split_instruction` reads a [processing instruction](https://www.w3.org/TR/xml/#sec-pi) from byte 0, returning the target name, data, and remaining input. The target must be an XML name. Exact `xml` in any case combination is reserved for the XML declaration; names like `xml-stylesheet` remain valid. Separating whitespace before the data is stripped, while trailing whitespace is preserved. Data is read up to the first `?>`, checked for UTF-8 and XML characters with line-ending normalization, and is neither entity-expanded nor executed.

```rattle
let input = b"<?xml version='1.0' encoding='UTF-8'?><?go x?><r/>";
assert!(xml::is_document(input));
let Some((target, data, rest)) = xml::split_instruction(b"<?go  &amp; ?><r/>") else { panic!() };
assert!(target == b"go" && data.as_slice() == b"&amp; " && rest == b"<r/>");
```

### Document Error Offsets

`xml::document_error_offset` validates a complete document and returns `None` on success. `xml::try_parse_dom` builds the DOM at the same time and returns `Ok(nodes)` on success. On failure, they return `Some(i)` and `Err(i)` respectively, using the same parsing steps.

`i` is a 0-based byte offset from the start of the original input, including any BOM and XML declaration. It points to the start of the first unparseable unit, such as a mismatched end tag, a text segment containing an invalid reference, or a malformed declaration. If a missing root element or unclosed element is only detected at end of input, `i` equals the input byte length.

```rattle
assert!(xml::document_error_offset(b"<tea>water</ice>") == Some(10));
assert!(xml::document_error_offset(b"<a>text &missing;</a>") == Some(3));
let Err(i) = xml::try_parse_dom(b"<a>") else { panic!() };
assert!(i == 3);
```

### Building a DOM

`xml::parse_dom` uses the same document rules as `xml::is_document`. It returns `Some(nodes)` only when the entire document parses successfully, and `None` on failure without returning partial results.

```rattle
let Some(nodes) = xml::parse_dom(b"<r><a/>text</r>") else { panic!() };
assert!(nodes.len() == 3 && nodes[0].1.is_none());
assert!(nodes[1].1 == Some(0) && nodes[2].1 == Some(0));
assert!(nodes[2].2.as_slice() == b"text");
```

`xml::Nodes` stores nodes in document order, each as `(NodeKind, Option<usize>, Vec<u8>, Attributes)`.

- For `Element`, the payload is the element name and attributes are stored in input order. For `TextNode`, `CDataNode`, and `CommentNode`, the payload is the content and the attribute list is empty.
- `NodeKind::ProcessingInstruction(target)` owns the target name, stores the instruction content in the payload field, and has an empty attribute list. Because the target uses `Vec<u8>`, `NodeKind` does not implement `Copy`; borrow it with `&nodes[i].0`.
- Parent indices are 0-based. The root element and any top-level comments or processing instructions have the document as parent, represented by `None`. The document itself, BOM, XML declaration, outside-root whitespace, and end tags do not occupy indices.
- The parser retains all nodes. Use `xml::is_document` to save memory when you only need to validate a document, or `xml::StreamParser` for low-memory event streaming.

### Streaming Pull / Event Parsing

`xml::StreamParser` is a chunked, low-memory XML 1.0 pull/event parser that retains only open element names and the current incomplete token rather than a full DOM tree. Call `feed(chunk)` with arbitrary byte slices (even 1 byte at a time), pull events with `next_event()` until `PullResult::NeedMore`, and call `finish()` at EOF to drain the remaining events and verify root completeness (`PullResult::Eof` or `PullResult::Error(offset)`). `xml::parse_events(input)` wraps `StreamParser` for single-buffer inputs.

```rattle
let mut parser = xml::StreamParser::new();
parser.feed(b"<menu><tea id='1'>");
parser.feed(b"black</tea></menu>");
parser.finish();
let xml::PullResult::Event(xml::XmlEvent::StartElement(name, _)) = parser.next_event() else { panic!() };
assert!(name.as_slice() == b"menu" && parser.depth() == 1);
```

- `XmlEvent` variants cover `StartElement(name, attrs)`, `EndElement(name)`, `EmptyElement(name, attrs)`, `Characters(text)`, `CDataSection(data)`, `CommentEvent(data)`, and `PiEvent(target, data)`.
- Handles UTF-8 BOM, XML 1.0 declarations, `>` inside quoted attribute values, multi-byte UTF-8, entity/character references, CRLF normalization, and comments/CDATA across arbitrary chunk splits without splitting events across boundaries.
- `PullResult::Error(offset)` reports the exact same 0-based byte offset as `document_error_offset` and `try_parse_dom`. Both `Eof` and `Error(offset)` are idempotent, and `feed` becomes a no-op after `finish()` or error.
- Inspection helpers include `depth()`, `offset()`, `is_finished()`, and `has_failed()`.

### Querying Elements in Rattle

`xml::select(&nodes, context, &steps)` takes nodes produced by `parse_dom`, a starting context, and a slice of `xml::QueryStep`, returning deduplicated element indices in document order. `None` starts at the document; `Some(i)` starts below node `i`. An empty path selects no nodes.

Each step has the form `(axis, name, predicates)` where `axis` is `QueryAxis::Child`, `QueryAxis::Descendant`, `QueryAxis::NextSibling`, or `QueryAxis::FollowingSibling`. An empty name acts as a wildcard. Predicates (`StepPred`) are evaluated left-to-right: `StepPred::Attr(attr_name, AttrOp, value)` tests attributes (`Present`, `Equal`, `Word`, `Prefix`, `Suffix`, `Substring`), `StepPred::Position(n)` keeps the 1-based `n`-th matching element per parent, and `StepPred::Last` keeps the last matching element per parent. `xml::select_union` and `xml::select_ns_union` evaluate unions of compiled branches and return deduplicated indices in document order.

```rattle
let Some(rows) = xml::parse_dom(b"<r><a class='red hot'/><a class='redder'/></r>") else { panic!() };
let mut preds = Vec::new();
preds.push(xml::StepPred::Attr(Vec::from(b"class"), xml::AttrOp::Word, Vec::from(b"red")));
let steps = [(xml::QueryAxis::Descendant, Vec::from(b"a"), preds)];
let hits = xml::select(&rows, None, &steps);
assert!(hits.len() == 1 && hits[0] == 1);
```

Each step scans all nodes once in order, using parent indices to determine scope or element-sibling state (skipping non-element nodes for `+` and `~`). Even when multiple ancestors match the previous step, a descendant appears at most once. Scratch space scales linearly with node count. Predicate evaluation preserves document order and scales linearly per predicate.

For string selectors, `xml::compile_css`, `xml::compile_css_list`, `xml::compile_xpath`, and `xml::compile_xpath_union` compile the supported CSS (including `>`, `+`, `~`, `:first-child`, `:last-child`, `:only-child`, `:empty`, `[a^='x']`, `[a$='x']`, `[a*='x']`, `[a~='x']`, and comma selector lists `a, b`) and XPath (including positional `[1]`, `[2]`, `[last()]`, `contains(@a, 'x')`, `starts-with(@a, 'x')`, `not(...)`, and `|` unions) subsets inside the verified core, returning `None` on invalid or unsupported syntax without executing partial paths. `xml::query_css(&rows, context, selector)` and `xml::query_xpath(&rows, context, path)` compile and evaluate in one call:

```rattle
let Some(rows) = xml::parse_dom(b"<menu><tea id='1' class='hot'>black</tea><tea id='2'>green</tea></menu>") else { panic!() };
let Some(css_hits) = xml::query_css(&rows, None, b"menu > tea.hot") else { panic!() };
let Some(xpath_hits) = xml::query_xpath(&rows, None, b"//tea[@id='2']") else { panic!() };
assert!(css_hits.len() == 1 && css_hits[0] == 1);
assert!(xpath_hits.len() == 1 && xpath_hits[0] == 3);
```

### Serializing a DOM

`xml::serialize_dom(&nodes)` converts a preorder `Nodes` arena back into UTF-8 XML 1.0 bytes, returning `Some(bytes)` on success or `None` if the arena violates XML 1.0 well-formedness rules.

```rattle
let Some(rows) = xml::parse_dom(b"<r a='x&#9;y'>hello &amp; <b/></r>") else { panic!() };
let Some(encoded) = xml::serialize_dom(&rows) else { panic!() };
assert!(encoded.as_slice() == b"<r a=\"x&#9;y\">hello &amp; <b/></r>");
```

- Uses an explicit open-element stack with no recursion, closing finished ancestors in LIFO order and emitting empty elements as `<name .../>`.
- Validates every element name, attribute name (pairwise distinct), attribute value, text, CDATA, comment, and processing instruction target/data before emitting bytes.
- Rejects arenas with missing or multiple root elements, top-level text or CDATA, dangling or out-of-preorder parent indices, attributes attached to non-elements, `]]>` inside CDATA, `--` or trailing `-` inside comments, reserved `xml` PI targets, or `?>` inside PI data.

### Canonical XML 1.0 (W3C C14N 1.0)

`xml::canonicalize_dom(&nodes, with_comments)` and `xml::canonicalize_xml(input, with_comments)` render deterministic [W3C Canonical XML 1.0](https://www.w3.org/TR/xml-c14n/) UTF-8 bytes (verified against Nokogiri/libxml2 `doc.canonicalize(XML_C14N_1_0)`):

```rattle
let Some(out) = xml::canonicalize_xml(
    b"<r xmlns:a='urn:2' xmlns:b='urn:1' a:k='1' b:k='2' z='3' a='4'/>",
    false,
) else { panic!() };
assert!(out.as_slice() == b"<r xmlns:a=\"urn:2\" xmlns:b=\"urn:1\" a=\"4\" z=\"3\" b:k=\"2\" a:k=\"1\"></r>");
```

- Uses `xml::escape_c14n_text` (`&amp;`, `&lt;`, `&gt;`, `&#xD;`) and `xml::escape_c14n_attribute` (`&amp;`, `&lt;`, `&quot;`, `&#x9;`, `&#xA;`, `&#xD;`).
- Expands empty elements to start/end tag pairs (`<a></a>`), replaces CDATA with escaped text, strips XML declarations, adds C14N newlines around top-level PIs and comments, and omits or preserves comments according to `with_comments`.
- Eliminates redundant namespace declarations (`xmlns`, `xmlns:prefix`, and implicit `xmlns:xml`), sorts emitted namespace declarations strictly by prefix (`xmlns` first, then lexicographic UTF-8 byte order), and sorts non-namespace attributes strictly by `(namespace_uri, local_name)`.
- `xml::canonicalize_exc_dom(&nodes, &inclusive_prefixes, with_comments)` and `xml::canonicalize_exc_xml(input, &inclusive_prefixes, with_comments)` implement [W3C Exclusive Canonical XML 1.0](https://www.w3.org/TR/xml-exc-c14n/) (`xml-exc-c14n`), emitting only visibly utilized namespace declarations (plus any bound prefixes listed in `inclusive_prefixes`, including `#default`), verified byte-for-byte against Nokogiri/libxml2 `XML_C14N_EXCLUSIVE_1_0`.
- `xml/proofs/Canonical.antt` proves strict total order laws on UTF-8 byte comparison, sortedness preservation of namespace and attribute insertion, explicit-stack LIFO closing, and rejection of empty arenas.

### XML Namespaces 1.0 Resolution and Queries

`xml::is_ncname` checks whether a byte slice is a valid nonempty [NCName](https://www.w3.org/TR/xml-names/#NT-NCName) (an XML 1.0 Name with no `:`). `xml::split_qname` splits a [QName](https://www.w3.org/TR/xml-names/#NT-QName) into `(Option<&[u8]>, &[u8])`.

`xml::resolve_namespaces(&nodes)` and `xml::parse_dom_ns(input)` resolve [XML Namespaces 1.0](https://www.w3.org/TR/xml-names/) bindings in preorder using an explicit scope stack (no recursion), returning `Option<xml::NsNodes>` where each row is `(NodeKind, Option<usize>, Option<Vec<u8>>, Vec<u8>, NsAttrs)` and each resolved attribute is `(Option<Vec<u8>>, Vec<u8>, Vec<u8>)`:

- Supports default namespace inheritance and unbinding (`xmlns=""`), prefix binding/shadowing/restoration (`xmlns:p="uri"`), order-independent declarations on the declaring element, and the implicit `xml` prefix (`http://www.w3.org/XML/1998/namespace`).
- Unprefixed attributes do not inherit the default namespace. Namespace declaration attributes (`xmlns` and `xmlns:*`) are excluded from resolved attributes.
- Rejects unbound prefixes, empty prefix bindings (`xmlns:p=""`), reserved `xml`/`xmlns` URI or prefix violations, expanded attribute name collisions (`(ns_uri, local_name)`), malformed QNames, and colons in processing instruction targets.

`xml::select_ns(&ns_nodes, context, &steps)` and `xml::select_ns_union(&ns_nodes, context, &branches)` evaluate namespace-aware queries using `xml::NsMatch` (`AnyNs`, `NoNs`, `Uri(Vec<u8>)`) and `xml::NsStepPred` (`NsAttr`, `NsPosition(usize)`, `NsLast`). For string expressions, `xml::compile_xpath_ns`, `xml::compile_xpath_ns_union`, and `xml::query_xpath_ns(&ns_nodes, context, path, &bindings)` compile and evaluate XPath 1.0 paths and `|` unions with prefix bindings (`*`, `prefix:*`, `prefix:local`, unprefixed `local` matching no namespace per XPath 1.0, `[@attr]`, `[@prefix:attr='val']`, positional `[1]`/`[last()]` predicates, and the implicit `xml` prefix):

```rattle
let Some(rows) = xml::parse_dom_ns(b"<r xmlns='urn:a' xmlns:b='urn:b'><item/><b:item b:tag='hot'/></r>") else { panic!() };
let mut bindings = Vec::new();
bindings.push((Vec::from(b"b"), Vec::from(b"urn:b")));
let Some(hits) = xml::query_xpath_ns(&rows, None, b"//b:item[@b:tag='hot']", &bindings) else { panic!() };
assert!(hits.len() == 1 && hits[0] == 2);
```

## Formal Verification and Testing

```sh
# Requires matching Rattle sources and compiler, plus Ruby with Nokogiri installed
./verify.sh
# Or when using mise
mise exec ruby@3.4.13 -- ./verify.sh
```

The [verification script](verify.sh) runs Rattle proof checking and unit tests, and compares the tested CLI byte-for-byte against the `.verdict` produced by Rattle. The properties below hold for arbitrary input byte sequences under Rattle's [threat model](https://github.com/RattleNative/rattle/blob/7c0765227a32f948c446ee9b950e872c74937faf/rattle/docs/THREAT_MODEL.md).

| Area | Proven properties |
| --- | --- |
| [Core functions](xml/src/lib.rt) | All non-test functions are marked `#[total]` and match their AnTT specifications. |
| [Input validation](xml/proofs/Lib.antt) | Bytes before the error offset form a valid string, and no valid XML character can be read starting at that offset. When validation succeeds, both raw input and escaped output satisfy XML character rules. |
| [Reference decoding](xml/specs/Lib.antt) | Numeric accumulation does not overflow and results match the reference specification. [Round-trip proofs](xml/proofs/Properties.antt) cover every reference the escaper can emit. |
| [Names and tags](xml/proofs/Names.antt) | The scanned name and remainder reassemble to the original input, and the next character cannot extend the name. Name splitting and tag results are each unique. Every successful tag scan strictly reduces remaining byte length. |
| [Attribute parsing](xml/proofs/Attributes.antt) | Returned attribute names are pairwise distinct. Values satisfy the normalization specification, and every successful attribute or tag scan strictly reduces remaining byte length. |
| [Document structure](xml/proofs/Document.antt) | Every step consumes input. Only an end tag matching the innermost open element pops that name; mismatches fail. Reaching end of input requires a root element to have been seen and an empty stack. |
| [Streaming pull parser](xml/proofs/Stream.antt) | `StreamParser` (`new`, `feed`, `finish`, `next_event`, `depth`, `offset`, `is_finished`, `has_failed`) and `parse_events` are `#[total]`. Every yielded event corresponds to a verified `Step` transition with pairwise distinct attributes on start/empty elements; `parse_events` accepts if and only if the document passes `Document` and fails at the exact unique `Fault` offset (`NeedMore` is proven unreachable after `finish()`). |
| [DOM construction](xml/proofs/Dom.antt) | Returning nodes implies the document passes validation and the node sequence matches each step's output specification. Returning `None` implies the document specification rejects the input. |
| [Parent indices](xml/proofs/Parents.antt) | Every present parent index points to an earlier element node. Walking parent links strictly decreases indices, ruling out cycles. |
| [Document error offsets](xml/proofs/Dom.antt) | Failure offsets are within the input length. Every step before the offset succeeds, and the step at the offset is rejected or end of input lacks a complete root element. |
| [Result determinism](xml/proofs/Determinism.antt) | For any given input, the single-attribute, attribute-list, tag, content, processing-instruction, and document specifications each allow at most one result. Rejected documents also have a unique error offset. |
| [Element queries](xml/proofs/Query.antt) | For every compiled path or union of branches, an index appears in the result if and only if its node satisfies the [AnTT path/union evaluation specification](xml/specs/Lib.antt). All results are deduplicated in-bounds element indices in strictly ascending document order. |
| [Query compilation](xml/proofs/QueryParse.antt) | `compile_css`, `compile_css_list`, `compile_xpath`, `compile_xpath_union`, `query_css`, `query_xpath`, `compile_xpath_ns`, `compile_xpath_ns_union`, and `query_xpath_ns` are `#[total]` with strictly decreasing slice progress at every step, filter, and union branch. Compiled branch lists and paths are non-empty, every element local name and attribute key is a `ValidNCName`, CSS queries never produce absolute root overrides, namespace-aware XPath URIs resolve exclusively through bound non-empty prefixes (or implicit `xml`), and query helpers evaluate exclusively via `xml::select_union` / `xml::select_ns_union`. |
| [DOM serialization](xml/proofs/Serialize.antt) | `is_valid_name` is an exact decision procedure for `ValidName`; `append_attributes` accepts if and only if all attribute names are valid and pairwise distinct with valid UTF-8 XML values; `close_until` closes open elements in LIFO order while preserving bounds; `serialize_dom` emits a trace-verified byte stream and rejects empty or malformed arenas. |
| [XML Namespaces 1.0](xml/proofs/Namespaces.antt) | `is_ncname` and `split_qname` are exact decision procedures for `ValidNCName` and `IsQName`; `lookup_prefix` and `pop_scopes` match their reversed-stack specifications; `resolve_attrs` proves pairwise distinct expanded attribute names (`NsDistinct`) and `ValidNCName` local names; `resolve_namespaces` preserves node count, kinds, and parent indices while proving `ValidNCName` on all element local names and PI targets; `select_ns` returns strictly ascending, exact, in-bounds element indices. |
| [Chunking and length](xml/specs/Lib.antt) | Escaping arbitrary splits and concatenating equals escaping once for both `escape_text` and `escape_attribute`. For input length `n`, text output is between `n` and `5n` bytes and attribute output is between `n` and `6n` bytes. |
| [Syntax and invertibility](xml/proofs/Properties.antt) | Escaped text contains no raw `<`, `>`, or CR; escaped attributes also contain no raw `"`, Tab, or LF; every `&` starts a complete specified reference accepted by `decode_reference`. Both `escape_text` and `escape_attribute` round-trip directly through the parser's `specs.normalize` on every valid UTF-8 XML string, proving injectivity. |
| [CLI syscalls](cli/specs/Lib.antt) | `escape_text`: bytes written are a prefix of the escaped bytes read so far, with at most 40,960 bytes pending; exit 0 means EOF and all output flushed, exit 1 means read/write failure (including zero-byte write). [`xml_check`](xml_check/specs/Lib.antt): every syscall is `read(0, ...)` only (`OnlyReads`); exit 0 means EOF reached and `StreamParser` accepted the full streamed trace, exit 1 means `StreamParser` rejected the stream, exit 2 means `read(2)` error. |
| [CLI proofs](cli/proofs/Lib.antt) | Covers short writes, zero-byte writes, streaming pull validation, and error handling. Both [escape_text](cli/proofs/Guarantee.antt) and [xml_check](xml_check/proofs/Guarantee.antt) entrypoint contract checks pin `main`'s guarantee (`may_panic = false`, `detaches = true`). |

The CLI may block waiting for input. The proofs do not promise runtime bounds, memory usage, or freedom from resource exhaustion. The inverse function in the specification is used only for proofs; external parsers and Ruby code are outside the AnTT proof boundary.

| Test suite | Coverage |
| --- | --- |
| [Rattle unit tests](xml/src/tests.rt) | 67 cases covering UTF-8 errors, first error offsets, entities, attribute escaping and validation, name/NCName/QName checks, mixed content, declarations, processing instructions, document structure, chunked streaming pull parsing (1-byte through 64-byte chunks, error offsets, idempotence, and 512-level nesting), DOM parsing, DOM serialization (including 4,096-level nested round-trips and malformed arena rejections), XML Namespaces 1.0 scoping/violations, CSS substring operators (`^=`, `$=`, `*=`, `~=`), CSS selector lists and XPath/namespaced XPath unions, and plain plus namespace-aware queries. Walks all 1,114,112 Unicode code points to test name rules and decimal/hexadecimal references. |
| [Streaming CLI tests](tests/stream.py) | `escape_text`: all 65,536 byte pairs, 8 KiB and 16 KiB boundaries, read failure on a directory, write failure on `/dev/full`, and deterministic `ptrace` zero-byte write fault injection. [`xml_check`](tests/xml_check.py): valid/invalid XML 1.0 corpus, 8–32 KiB buffer boundaries, 1-byte pipe trickle, 512-level nesting, and directory read failure (exit 2). |
| [Nokogiri interop tests](tests/nokogiri.rb) | 6 examples and all 1,112,033 XML 1.0 valid character values, strictly parsed in batches and compared verbatim. |
| [Tag interop tests](tests/tags.rb) | Reads 16 documents with Nokogiri Reader, comparing 50 tag events for kind, name, and order, plus 19 attribute names and values, confirming full input consumption. Also checks rejection of 8 malformed documents. |
| [Content and document interop tests](tests/tags.rb) | Compares 12 content nodes against Nokogiri DOM. Combines two sets of 8 tokens (including empty string) into 8,192 sequences of length 4, comparing `is_document`, `document_error_offset`, and `parse_dom` against Nokogiri strict mode acceptance/rejection, and round-tripping all 416 accepted documents through `serialize_dom` and `parse_dom`. Because Nokogiri 1.19.7's Reader preserves raw CRLF in CDATA, DOM mode is used here to check line endings. |
| [Query and namespace interop tests](tests/tags.rb) | Combines 4 contexts and two-step paths into 144 cases, compares 68 CSS and XPath string queries (including substring operators and unions) plus 17 namespace-aware XPath string queries (root and branch contexts) against Nokogiri, checks 25 XML Namespaces 1.0 acceptance/rejection and root-resolution cases against Nokogiri / libxml2, and streams 8 attribute-heavy documents 1 byte at a time through `StreamParser` against Nokogiri Reader. Does not require RattleRuby. |
| [Proof mutation tests](tests/mutations.py) | Mutates character ranges, offsets, escaping outputs, reference carry, entity substitution, escape table, exit codes (both `escape_text` and `xml_check`), and left inverse in a temporary package. Also breaks name bounds, start-character state, whitespace checks, and both tag recognizers. Attribute mutations cover whitespace replacement, CRLF, quotes, `=`, and two name-comparison bugs. Includes 7 content/document mutations, 4 DOM mutations (parent index, dropped attribute, CDATA kind, missing parent), 8 BOM/declaration/PI/error-offset mutations, 10 query evaluation/union mutations, 8 CSS/XPath and namespaced XPath compiler mutations, 6 serialization mutations, 6 XML Namespaces 1.0 mutations, and 4 streaming pull parser mutations. All 73 mutations must fail at their designated locations. |

## Escaping Rules

Handles raw text inside elements per [XML 1.0 §2.4](https://www.w3.org/TR/xml/#syntax) and [§2.11](https://www.w3.org/TR/xml/#sec-line-ends).

| Input | Output | Purpose |
| --- | --- | --- |
| `&` | `&amp;` | Preserves literal ampersands, even for input like `&amp;` |
| `<` | `&lt;` | Preserves literal less-than signs |
| `>` | `&gt;` | Prevents forming `]]>` |
| CR | `&#13;` | Preserves carriage returns that XML parsers otherwise normalize |

All other bytes are preserved verbatim, including quotes, LF, and multi-byte UTF-8 characters. Callers of `escape_text` and the CLI must ensure the input is valid; use `try_escape_text` when validation is needed. For double-quoted attribute values per [XML 1.0 §3.3.3](https://www.w3.org/TR/xml/#AVNormalize), use `escape_attribute` or `try_escape_attribute`, which additionally escape `"`, Tab (`&#9;`), and LF (`&#10;`). None of these escaping interfaces are intended for CDATA sections or HTML sanitization.

The [implementation and contracts](xml/src/lib.rt) require the output to equal the byte sequence defined by the [AnTT specification](xml/specs/Lib.antt). The [loop invariant](xml/proofs/Invariants.antt) connects the emitted prefix with the escaped remaining input. The [chunking property](xml/specs/Lib.antt) proves that splitting input at any byte boundary, escaping each half, and concatenating the outputs equals escaping the whole input at once. CLI I/O and Nokogiri parsing behavior are verified by tests.

## Optional Integrations and Compatibility Layers

The core `//xml` library is independent of Ruby and Rails. The optional layers below show one concrete integration path—embedding RattleXML in RattleRuby to serve a read-only Nokogiri XML API subset and a Rails helper load shim.

### RattleRuby Read-Only XML API (Nokogiri Subset)

This integration is optional. It requires the `rattle/examples/rattleruby` sources in the sibling Rattle checkout, which are not yet included in the public revision `7c0765227` noted above. The [build script](build-rattleruby.py) patches a temporary copy with the [VM bridge](integration/rattle_xml.rt) and links `//xml` directly into `build/rattleruby-xml`. The original RattleRuby sources and binary are left untouched.

```sh
# Build the binary only with ./build-rattleruby.py
# Build and compare against CRuby with Nokogiri installed
mise exec ruby@3.4.13 -- ./check-dom.sh
./build/rattleruby-xml -I "$PWD/compat/lib" <<'RB'
require "rattle_xml"
doc = Nokogiri.XML("<tea id='1'>water<b>ice</b><!--skip--></tea>")
puts doc.root["id"]
puts doc.root.text
RB
```

The example prints `1` and `waterice`. Enable the [read-only API](compat/lib/rattle_xml.rb) with `require "rattle_xml"` or `-r rattle_xml`. Requiring only `nokogiri` retains the Rails load-shim behavior described below.

- `RattleXML.parse`, `Nokogiri.XML`, `Nokogiri::XML.parse`, and `Nokogiri::XML::Document.parse` each accept a single UTF-8 string. Malformed input or unsupported constructs raise `Nokogiri::XML::SyntaxError` whose message includes the byte error offset described above. Error recovery, extra arguments, and configuration blocks are not supported.
- Supported accessors include `root`, `parent`, `document`, `children`, `element_children`, `name`, `type`, `keys`, and `node["id"]`. `children` is a frozen Ruby `Array` and does not provide Nokogiri `NodeSet` query methods.
- `text` and `content` on elements and documents concatenate descendant text and CDATA nodes in order, skipping comments and processing instructions. Processing instruction nodes support `processing_instruction?`, `name`, and `content`.
- `doc.to_xml` (and `RattleXML.serialize(doc)`) serializes a parsed document back into UTF-8 XML 1.0 bytes via the verified `xml::serialize_dom` core. Serialization options and blocks are rejected with `ArgumentError`. Fragment parsing and HTML sanitization are not supported.
- `doc.canonicalize(mode = XML_C14N_1_0, inclusive_namespaces = nil, with_comments = false)` and `element.canonicalize(mode = XML_C14N_1_0, inclusive_namespaces = nil, with_comments = false)` (along with `RattleXML.canonicalize(doc, with_comments = false)` and `RattleXML.canonicalize_exc(doc, inclusive_namespaces = nil, with_comments = false)`) render document and subtree W3C Canonical XML 1.0 (`Nokogiri::XML::XML_C14N_1_0`, inheriting in-scope namespaces and ancestor `xml:*` attributes onto the subtree apex) and Exclusive Canonical XML 1.0 (`Nokogiri::XML::XML_C14N_EXCLUSIVE_1_0`, with optional inclusive prefix array including `"#default"`) via the verified `xml::canonicalize_dom`, `xml::canonicalize_exc_dom`, `xml::canonicalize_subtree_dom`, and `xml::canonicalize_exc_subtree_dom` core.
- `RattleXML.parse_ns(xml)` parses and resolves XML Namespaces 1.0 bindings via verified `xml::resolve_namespaces`, returning a frozen `RattleXML::NsDocument` whose `NsNode` elements expose `namespace_uri`, `local_name`, `attributes`, `attr(ns_uri, local)`, `select_ns(steps)`, and `xpath(expr, bindings = {})` / `at_xpath(expr, bindings = {})` (backed by verified `xml::compile_xpath_ns_union` and `xml::select_ns_union`, including positional `[n]` and `[last()]` predicates). Namespace violations raise `RattleXML::NamespaceError` (`< Nokogiri::XML::SyntaxError`).
- `RattleXML.events(xml)` returns the frozen list of verified XML events produced by `xml::parse_events` (`:start_element`, `:end_element`, `:empty_element`, `:text`, `:cdata`, `:comment`, `:pi`), raising `Nokogiri::XML::SyntaxError` with the exact byte offset on malformed XML.

#### Using the CSS and XPath Subset

```ruby
require "rattle_xml"
doc = Nokogiri.XML("<menu><tea id='1' class='hot'>black tea</tea><tea id='2'>green tea</tea></menu>")
puts doc.css("menu > tea").map { |tea| tea["id"] }.join(",")  # 1,2
puts doc.at_css("tea.hot").text                              # black tea
puts doc.root.xpath("./tea[@id]").size                       # 2
puts doc.at_xpath("//tea[@id='2']").text                     # green tea
```

| Query | Supported syntax |
| --- | --- |
| CSS | `tea`, `*`, `#one`, `.hot`, `tea.hot[lang='en']`, `[id]`, `[class^='r']`, `[class$='d']`, `[class*='ed']`, `[class~='hot']`, `:first-child`, `:last-child`, `:only-child`, `:empty`, `menu tea`, `menu > tea`, `a + b`, `a ~ b`, `a, b > c` |
| XPath | `/menu/tea`, `//tea`, `tea`, `./tea`, `.//tea`, `*`, `tea[@id]`, `tea[@id="2"]`, `tea[1]`, `tea[last()]`, `tea[contains(@class, 'hot')]`, `tea[starts-with(@id, 'a')]`, `tea[not(@id)]`, `tea[not(contains(@class, 'x'))]`, `//a \| //b` |

`css` searches descendants below the current node. XPath `/` and `//` start at the document, while `./`, `.//`, and unprefixed paths start at the current node. Names and attribute values are case-sensitive. Attribute filters match parsed values. Queries on `Nokogiri::XML::Document` apply without namespace resolution; use `RattleXML.parse_ns(xml)` and `NsNode#xpath` / `NsNode#select_ns` for namespace-aware queries.

`css` and `xpath` return a read-only `Nokogiri::XML::NodeSet` supporting `each`, `map`, `[]`, `size`, `first`, `last`, `empty?`, and `text`. `at_css` and `at_xpath` return the first matching original node, or `nil` if none matches. Each query copies element names and attributes from parsed data for the core engine to match, and currently computes the full result even when only the first match is requested.

Only a single query string is accepted per call. CSS escapes, parameterized pseudo-classes (such as `:nth-child(...)`), and returning XPath attribute/text/scalar nodes are not supported. Unparseable queries raise `Nokogiri::CSS::SyntaxError` or `Nokogiri::XML::XPath::SyntaxError` without executing any partial path.

The [acceptance script](tests/dom/check.rb) runs the same program on CRuby/Nokogiri and RattleRuby, comparing 35 nodes across 5 documents as well as [113 queries](tests/dom/query.rb) (covering CSS sibling combinators, structural pseudo-classes, substring operators, XPath positional predicates, predicate functions, and CSS/XPath unions), first-match results, and node identity. It also runs [serialization, canonicalization, namespace, and event checks](tests/dom/serialize_ns.rb)—verifying 6 `to_xml` round-trips, 6 C14N 1.0 outputs, and 10 Exclusive C14N 1.0 outputs byte-for-byte against CRuby/Nokogiri strict mode, XML Namespaces 1.0 scoping/shadowing/queries (`select_ns` and namespaced `xpath`) and 7 namespace rejections, and 7 streaming event kinds. A 256-level nested element test covers text extraction and overlapping ancestors. RattleRuby also tests 15 error offsets, 34 rejected queries, unsupported operations, serialization/parse/canonicalize option rejections, and node freezing. This suite is separate from `./verify.sh`. AnTT proofs cover the Rattle XML core including serialization, Canonical XML 1.0, Exclusive Canonical XML 1.0, namespaces, streaming pull parsing, and CSS/XPath string compilation; VM bridging and the Ruby layer are verified by tests.

### Rails Action View Text Helper Load Shim

When running RattleRuby, place `-I /path/to/rattle-xml/compat/lib` ahead of gem load paths. This directory is opt-in for RattleRuby only; CRuby tests continue to use upstream Nokogiri. No changes to Rails, Loofah, or other installed gems are needed.

`compat/lib/nokogiri.rb` defines in Ruby the document and fragment classes that Loofah subclasses on load, and reports that Gumbo and libxml2 are unavailable. Rails acceptance tests use `rattleruby.openssl` without loading `rattle_xml`. This layer has no AnTT proofs. **Do not rely on it for HTML sanitization.** When non-empty input needs parsing, `sanitize`, `strip_tags`, `strip_links`, and default `simple_format` raise `NotImplementedError`.

#### Re-running Acceptance Tests

This optional test depends on `rattle/examples/rattleruby`, which is not yet included in the public Rattle revision mentioned above. It requires the sibling RattleRuby sources (including `rails/activated_gems.rb` and `rails/routed_json.rb`), a built `rattleruby.openssl`, and RattleRuby's Rails test gems. Local testing used CRuby 3.4.13, Rails 8.1.4.1, Loofah 2.25.3, rails-html-sanitizer 1.7.2, and Nokogiri 1.19.7. Override executables with `RAILS_RUBY` and `RATTLERUBY`.

```sh
(cd ../rattle/rattle && build/bazel build //examples/rattleruby:rattleruby.openssl)
./check-rails.sh
./check-rails.sh --require-full-boot
```

The [acceptance script](tests/rails/check.rb) runs a controlled comparison in a temporary directory with the same RattleRuby binary, differing only in whether `compat/lib` is added. Reference output is produced by CRuby running the upstream gems. The tests reuse RattleRuby's other compatibility shims and single-threaded Map preload fix.

| Case | Without `compat/lib` | With `compat/lib` |
| --- | --- | --- |
| [TextApp](tests/rails/text_app.rb) | Missing native extension when loading `TextHelper` | All 55 initializers complete; output matches CRuby line-for-line |
| RattleRuby's `rails/app.rb` | Completes 110/116; missing `nokogiri/nokogiri` | Completes 116/116; all initializer logs match CRuby, then stops on SQLite load |

TextApp uses upstream Action View text helpers and invokes the application's registered Rack endpoint directly, checking 200 and 404 responses. This test does not go through Rails routing, middleware, or a database. An additional [10 rejection tests](tests/rails/reject.rb) confirm each unsupported call raises the expected exception.

Default mode requires ProbeApp's 116 initializers to match CRuby line-for-line, and also runs RattleRuby's `rails/routed_json.rb`. That app exercises Rails routing and controllers; three requests must return 200, 404, and 200 with identical response bodies. This routing test does not use a database.

ProbeApp currently cannot activate the `sqlite3` gem after initialization finishes. The acceptance script records the gem versions activated by CRuby and re-runs using RattleRuby's `rails/activated_gems.rb`, confirming it passes version checks and stops on the missing `sqlite3/sqlite3_native`. Default mode marks this known SQLite failure as `PENDING`. Any other unexpected failure or regression back to 110 initializers fails the test.

`--require-full-boot` requires the full app under the original load setup to also return the same two SQLite query results as CRuby, and currently exits with status 1.

## Roadmap

1. Reduce arena projection copying across repeated RattleRuby queries (e.g., cached native handles once supported by RattleRuby's heap).
2. Re-run strict RattleRuby/Rails acceptance checks once SQLite is supported.

## License

[Apache License 2.0](LICENSE). CLI read/write contracts and proofs are adapted from Rattle's `cat` example; see [NOTICE](NOTICE).
