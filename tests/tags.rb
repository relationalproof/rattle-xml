# Replay an independent XML reader's events against the public Rattle API.
require "nokogiri"
require "tmpdir"

ROOT = File.expand_path("..", __dir__)
local = File.expand_path("../rattle/rattle/build/bazel", ROOT)
bazel = ENV["BAZEL"] || (File.executable?(local) ? local : "bazel")

def bytes(value)
  'b"' + value.bytes.map { |b| format("\\x%02x", b) }.join + '"'
end

def events(xml)
  reader = Nokogiri::XML::Reader(xml) { |config| config.strict.nonet }
  reader.map do |node|
    kind = case node.node_type
           when Nokogiri::XML::Reader::TYPE_ELEMENT
             node.self_closing? ? "Empty" : "Start"
           when Nokogiri::XML::Reader::TYPE_END_ELEMENT
             "End"
           else
             raise "unexpected XML reader event #{node.node_type}"
           end
    [kind, node.name, kind == "End" ? {} : node.attributes]
  end
end

# Use only documents made of adjacent, attribute-free tags. Namespace
# resolution and XML text nodes are outside split_tag's contract.
names = ["a", "_id.2", "茶葉", "🌱-1", "café", "a\u0301", "a·b", "Δοκιμή"]
spaces = ["", " ", "\n", "\t", "\r", "\r\n", " \t ", "\r\n\t "]
count = 0
tests = names.each_with_index.map do |name, i|
  gap = spaces.fetch(i)
  xml = "<r><#{name}#{gap}><#{name}#{gap}/></#{name}#{gap}></r>"
  steps = events(xml).map do |kind, tag|
    count += 1
    <<~RT
      let Some((xml::TagKind::#{kind}, name, tail)) = xml::split_tag(rest) else { panic!() };
      assert!(name == #{bytes(tag)});
      rest = tail;
    RT
  end
  <<~RT
    #[test]
    fn document_#{i}() {
        let mut rest: &[u8] = #{bytes(xml)};
        assert!(xml::is_document(rest));
        #{steps.join}
        assert!(rest.len() == 0);
    }
  RT
end

# Reader also exposes the opening element's attributes on end events.
# An end tag itself has no attributes.
samples = [
  "<r a='1' b=\"2\"><child xmlid=''/></r>",
  "<茶\t產地 = '台灣'\n價格=\"&#x31;00\"/>",
  "<e a='\t\r\n\n\r ' b='&#9;&#xA;&#13;'/>",
  "<e a='&quot;&amp;&apos;&gt;&lt;' b='&amp;lt;'/>",
  "<e a='&#x1F331;' A='&#127793;'/>",
  "<e key='\"/>' other=\"'/>\"/>",
  "<e a='a\r&#10;b' b='a&#13;\nb' c='&#13;&#10;'/>",
  "<e z='z' a='a' x='x'/>",
]
attributes = 0
samples.each_with_index do |xml, i|
  steps = events(xml).map do |kind, tag, fields|
    count += 1
    checks = fields.each_with_index.map do |(name, value), index|
      attributes += 1
      <<~RT
        assert!(fields[#{index}].0.as_slice() == #{bytes(name)});
        assert!(fields[#{index}].1.as_slice() == #{bytes(value)});
      RT
    end
    <<~RT
      let Some((xml::TagKind::#{kind}, name, fields, tail)) = xml::split_tag_with_attributes(rest) else { panic!() };
      assert!(name == #{bytes(tag)} && fields.len() == #{fields.length});
      #{checks.join}
      rest = tail;
    RT
  end
  tests << <<~RT
    #[test]
    fn attributes_#{i}() {
        let mut rest: &[u8] = #{bytes(xml)};
        assert!(xml::is_document(rest));
        #{steps.join}
        assert!(rest.len() == 0);
    }
  RT
end

# Each document is one malformed tag, so rejection is comparable without
# asking a tag scanner to check document nesting or trailing content.
invalid = ["<a x='1' x='2'/>", "<a x='1'y='2'/>", "<a x=1/>", "<a x='<'/>",
           "<a x='&#0;'/>", "<a x='&unknown;'/>", "<a x='&#xD800;'/>", "<a x='cut/>"]
invalid.each_with_index do |xml, i|
  begin
    Nokogiri::XML(xml) { |config| config.strict.nonet }
    raise "Nokogiri accepted #{xml.inspect}"
  rescue Nokogiri::XML::SyntaxError
    tests << <<~RT
      #[test]
      fn rejected_#{i}() {
          assert!(xml::split_tag_with_attributes(#{bytes(xml)}).is_none());
          assert!(!xml::is_document(#{bytes(xml)}));
      }
    RT
  end
end

# Reader can preserve CR in CDATA. The DOM provides the XML 1.0
# end-of-line normalization required by the content API.
content = [
  "茶 &amp; &#x1f331;&#13;\n",
  "a\r\nb\rc\t]]&gt;d",
  "<![CDATA[x\r\ny\rz<&amp;]]>",
  "<!--a\r\nb-c<&no;-->",
  "left<![CDATA[<]]><!--a-b-->right",
  "<!--before-->&lt;<![CDATA[]]]><!--after-->",
]
nodes = 0
content.each_with_index do |body, i|
  xml = "<r>#{body}</r>"
  root = Nokogiri::XML(xml) { |config| config.strict.nonet }.root
  checks = root.children.map do |node|
    kind = { 3 => "Text", 4 => "CData", 8 => "Comment" }.fetch(node.type)
    nodes += 1
    <<~RT
      let Some((xml::ContentKind::#{kind}, value, tail)) = xml::split_content(rest) else { panic!() };
      assert!(value.as_slice() == #{bytes(node.content)});
      rest = tail;
    RT
  end
  tests << <<~RT
    #[test]
    fn content_#{i}() {
        assert!(xml::is_document(#{bytes(xml)}));
        let mut rest: &[u8] = #{bytes(body + "</r>")};
        #{checks.join}
        assert!(rest == b"</r>");
    }
  RT
end

# Every sequence of four tokens, including the empty token. The bit at
# position i records strict acceptance of the i-th document in base 8.
alphabets = [
  ["", "<a>", "</a>", "<b>", "</b>", "<e/>", "x", "<!--c-->"],
  ["", "\uFEFF", "<?xml version='1.0'?>", "<?go x?>", "<r>", "</r>", "<r/>", "\n"],
]
outcomes = []
alphabets.each_with_index do |tokens, index|
  results = tokens.repeated_permutation(4).map do |parts|
    begin
      Nokogiri::XML(parts.join) { |cfg| cfg.strict.nonet }
      "1"
    rescue Nokogiri::XML::SyntaxError
      "0"
    end
  end
  outcomes.concat(results)
  expected = [results.join].pack("b*")
  tests << <<~RT
    #[test]
    fn short_documents_#{index}() {
        let tokens: [&[u8]; 8] = [#{tokens.map { |t| bytes(t) }.join(", ")}];
        let expected = #{bytes(expected)};
        for i in 0usize..4096 {
            let mut input = Vec::new();
            for divisor in [512usize, 64, 8, 1] {
                assert!(divisor > 0);
                for &b in tokens[(i / divisor) % 8] {
                    input.push(b);
                }
            }
            let ok = (expected[i / 8] & (1u8 << (i % 8))) != 0;
            assert!(xml::is_document(&input) == ok);
            let parsed = xml::parse_dom(&input);
            assert!(parsed.is_some() == ok);
            assert!(xml::document_error_offset(&input).is_none() == ok);
            if let Some(rows) = parsed {
                let Some(encoded) = xml::serialize_dom(&rows) else { panic!() };
                let Some(again) = xml::parse_dom(&encoded) else { panic!() };
                assert!(again.len() == rows.len());
                for j in 0..rows.len() {
                    assert!(again[j].1 == rows[j].1);
                    assert!(again[j].2.as_slice() == rows[j].2.as_slice());
                    assert!(again[j].3.len() == rows[j].3.len());
                }
            }
        }
    }
  RT
end

# Every element's id equals its arena index. Compare the entire list of
# indices, including document order when several ancestors match.
tree = "<r id='0'><a id='1'><a id='2'><b id='3'/></a>text<b id='5'/></a>" +
       "<!--gap--><b id='7'><a id='8'/></b></r>"
document = Nokogiri::XML(tree) { |cfg| cfg.strict.nonet }
contexts = [document, document.root, document.at_xpath("//a"), document.at_xpath("/r/b")]
axes = ["/", "//"]
kinds = ["*", "a", "b"]
plans = contexts.product(axes, kinds, axes, kinds)
answers = plans.flat_map do |node, axis, name, next_axis, next_name|
  hits = node.xpath(".#{axis}#{name}#{next_axis}#{next_name}").map { |hit| Integer(hit["id"]) }
  [hits.length, *hits].fill(0, hits.length + 1...10)
end
tests << <<~RT
  #[test]
  fn query_axes() {
      let Some(rows) = xml::parse_dom(#{bytes(tree)}) else { panic!() };
      let origins = [None, Some(0usize), Some(1), Some(7)];
      let names: [&[u8]; 3] = [b"", b"a", b"b"];
      let expected = #{bytes(answers.pack("C*"))};
      for i in 0usize..#{plans.length} {
          let a0 = if i / 18 % 2 == 1 { xml::QueryAxis::Descendant } else { xml::QueryAxis::Child };
          let a1 = if i / 3 % 2 == 1 { xml::QueryAxis::Descendant } else { xml::QueryAxis::Child };
          let steps = [
              (a0, Vec::from(names[i / 6 % 3]), Vec::new()),
              (a1, Vec::from(names[i % 3]), Vec::new()),
          ];
          let hits = xml::select(&rows, origins[i / 36], &steps);
          assert!(hits.len() == expected[10 * i] as usize);
          for j in 0usize..hits.len() {
              assert!(j < 9);
              assert!(hits[j] == expected[10 * i + j + 1] as usize);
          }
      }
  }
RT

# Differential XML Namespaces 1.0 checks against Nokogiri / libxml2.
ns_cases = [
  "<a/>",
  "<a:b/>",
  "<a:b xmlns:a=\"urn:1\"/>",
  "<a xmlns:p=\"\"/>",
  "<a xmlns=\"\"/>",
  "<a xmlns=\"http://www.w3.org/XML/1998/namespace\"/>",
  "<a xmlns=\"http://www.w3.org/2000/xmlns/\"/>",
  "<a xmlns:xml=\"http://www.w3.org/XML/1998/namespace\"/>",
  "<a xmlns:xml=\"urn:other\"/>",
  "<a xmlns:p=\"http://www.w3.org/XML/1998/namespace\"/>",
  "<a xmlns:p=\"http://www.w3.org/2000/xmlns/\"/>",
  "<a xmlns:xmlns=\"http://www.w3.org/2000/xmlns/\"/>",
  "<a xmlns:xmlns=\"urn:x\"/>",
  "<a xml:lang=\"en\"/>",
  "<a p:k=\"1\" xmlns:p=\"urn:x\"/>",
  "<a xmlns:p=\"urn:x\" xmlns:q=\"urn:x\" p:k=\"1\" q:k=\"2\"/>",
  "<a xmlns=\"urn:x\" k=\"1\" p:k=\"2\" xmlns:p=\"urn:x\"/>",
  "<a:b:c xmlns:a=\"urn:x\"/>",
  "<:a/>",
  "<a:/>",
  "<xmlns/>",
  "<xmlns:a/>",
  "<?a:b x?><r/>",
  "<r xmlns=\"urn:1\"><a xmlns=\"\"><b/></a></r>",
  "<r xmlns:p=\"urn:1\"><p:a xmlns:p=\"urn:2\"><p:b/></p:a><p:c/></r>",
]
ns_checks = ns_cases.each_with_index.map do |sample, idx|
  doc = Nokogiri::XML(sample) { |cfg| cfg.nonet }
  if doc.errors.empty?
    root = doc.root
    href = root.namespace&.href
    href_check = href ? "let Some(ns) = &rows[0].2 else { panic!() }; assert!(ns.as_slice() == #{bytes(href)});" : "assert!(rows[0].2.is_none());"
    <<~CASE
      {
          let Some(rows) = xml::parse_dom_ns(#{bytes(sample)}) else { panic!() };
          assert!(rows.len() > 0);
          assert!(rows[0].3.as_slice() == #{bytes(root.name)});
          #{href_check}
      }
    CASE
  else
    "assert!(xml::parse_dom_ns(#{bytes(sample)}).is_none()); // case #{idx}"
  end
end
tests << <<~RT
  #[test]
  fn namespaces_match_nokogiri() {
      #{ns_checks.join("\n")}
  }
RT

# Differential CSS and XPath string compilation checks against Nokogiri 1.19.7.
query_doc = "<?go now?><r id='root'><a id='one' class='red blue' data-x='a &amp; b'>" +
  "A<a id='two' class='red'><b id='42' class='blue&#9;red'>B</b></a>" +
  "<b id='three' class='redder'>C</b><!--b--><![CDATA[D]]></a>" +
  "<a id='four' class='infrared' data-x=''/><b id='five'/>" +
  "<茶 id='六' 產地='台灣'>茶</茶><a.b id='dot'/></r>"
qdom = Nokogiri::XML(query_doc) { |cfg| cfg.strict.nonet }
qroot = qdom.root
qbranch = qroot.element_children.first
css_root_queries = ["*", "r", "r > *", "r a", "a > b", "a b", "a a > b", "a > a > b",
  "a.red", ".blue.red", "#one", "#42", "a#one.red[data-x]", "[id=42]", "[class]",
  "a[data-x='']", "[data-x = \"a & b\"]", "a[class='red blue']", "r>a.red b.blue",
  "a  >  b", "a.missing", "茶[產地='台灣']", "missing *", "a[id=one]",
  "a[class^='red']", "a[class$='red']", "a[class*='red']", "a[class~='red']",
  "#five, #one, #42", "a.red, b.blue, #five", "b, a > b",
  "a + b", "a ~ b", "a + a", "a + a + b", "a ~ 茶", "a+b, b+茶", "r > a + a ~ b", "a.red + b",
  ":first-child", ":last-child", ":only-child", ":empty",
  "a:first-child", "b:last-child", "r > :first-child", "r > :last-child", "r > :empty", "a > :only-child"]
xpath_root_queries = ["*", "r", "/r", "/r/*", "//a", "//a//b", "/r/a/b", ".//b", "./r/a",
  "//a[@id]", "//a[@id = 'one'][@class]", "//*[@data-x='']", "//*[@data-x=\"a & b\"]",
  "//a[@class='red blue']/a/b", "//a.b", "//茶[@產地='台灣']", "//missing", "//a//missing",
  "//b | //a[@id='one']", "/r/b | /r/a/a/b | /r/a/b", "//a[@id='four'] | //a[@id='four']",
  "//a[1]", "//a[2]", "//a[last()]", "//a[ last ( ) ]", "//a[0]", "/r/*[1]", "/r/*[last()]",
  "//a[@class][1]", "//a[2][@id='four']", "//a[1][@id='four']", "/r/a[1]/b[last()]",
  "//*[contains(@class, 'red')]", "//*[contains(@class, '')]", "//*[starts-with(@class, 'red')]",
  "//*[starts-with(@class, '')]", "//*[not(@class)]", "//*[not(@class='redder')]",
  "//*[not(contains(@class, 'red'))]", "//*[not(starts-with(@class, 'red'))]",
  "//*[not(contains(@class, ''))]", "//a[contains(@class, 'red')][last()]",
  "//*[text()]", "//*[text()='A']", "//*[text()='D']", "//*[contains(text(), 'A')]",
  "//*[contains(text(), 'D')]", "//*[starts-with(text(), 'B')]", "//*[not(text())]",
  "//*[not(text()='B')]", "//*[not(contains(text(), 'A'))]", "//a[contains(text(), '')]"]
css_branch_queries = ["a", "*", "#one", "#five", "a b", "a > b", "b", "a + b", "a ~ b"]
xpath_branch_queries = ["b", "./b", ".//b", "//b", "/r/b", "a/b", ".//*", ".//a", "a//b",
  ".//b[1]", ".//b[last()]", "./*[1]", "./*[last()]"]

query_total = 0
[
  ["css_root", qdom, "None", true, css_root_queries],
  ["xpath_root", qdom, "None", false, xpath_root_queries],
  ["css_branch", qbranch, "Some(2)", true, css_branch_queries],
  ["xpath_branch", qbranch, "Some(2)", false, xpath_branch_queries],
].each do |label, ctx, ctx_rt, is_css, list|
  checks = list.map do |expr|
    query_total += 1
    expected_ids = (is_css ? ctx.css(expr) : ctx.xpath(expr)).map { |el| el["id"] }
    fn_name = is_css ? "query_css" : "query_xpath"
    id_asserts = expected_ids.each_with_index.map do |id, idx|
      "let h#{idx} = hits[#{idx}]; assert!(h#{idx} < rows.len() && rows[h#{idx}].3.len() > 0 && rows[h#{idx}].3[0].1.as_slice() == #{bytes(id)});"
    end.join(" ")
    <<~CHECK
      {
          let Some(hits) = xml::#{fn_name}(&rows, #{ctx_rt}, #{bytes(expr)}) else { panic!() };
          assert!(hits.len() == #{expected_ids.length});
          #{id_asserts}
      }
    CHECK
  end
  tests << <<~RT
    #[test]
    fn compiled_queries_#{label}() {
        let Some(rows) = xml::parse_dom(#{bytes(query_doc)}) else { panic!() };
        #{checks.join("\n")}
    }
  RT
end

# Compare streaming 1-byte chunked pull parser against Nokogiri Reader events across samples.
stream_checks = samples.each_with_index.map do |xml_doc, idx|
  expected = events(xml_doc)
  asserts = expected.each_with_index.map do |(kind, tag, fields), eidx|
    variant = case kind
              when "Start" then "StartElement(ref nm, ref attrs)"
              when "Empty" then "EmptyElement(ref nm, ref attrs)"
              when "End" then "EndElement(ref nm)"
              end
    attr_checks = kind == "End" ? "" : fields.each_with_index.map do |(k, v), aidx|
      "assert!(attrs[#{aidx}].0.as_slice() == #{bytes(k)} && attrs[#{aidx}].1.as_slice() == #{bytes(v)});"
    end.join(" ")
    len_check = kind == "End" ? "" : "assert!(attrs.len() == #{fields.length});"
    "let xml::XmlEvent::#{variant} = evs[#{eidx}] else { panic!() }; assert!(nm.as_slice() == #{bytes(tag)}); #{len_check} #{attr_checks}"
  end.join("\n        ")
  <<~RT
    #[test]
    fn stream_sample_#{idx}() {
        let raw: &[u8] = #{bytes(xml_doc)};
        let mut p = xml::StreamParser::new();
        let mut evs = Vec::new();
        let mut rest = raw;
        while rest.len() > 0 {
            let (ch, next) = rest.split_at(1);
            p.feed(ch);
            rest = next;
            loop {
                match p.next_event() {
                    xml::PullResult::Event(ev) => evs.push(ev),
                    xml::PullResult::NeedMore => break,
                    _ => panic!(),
                }
            }
        }
        p.finish();
        loop {
            match p.next_event() {
                xml::PullResult::Event(ev) => evs.push(ev),
                xml::PullResult::Eof => break,
                _ => panic!(),
            }
        }
        assert!(evs.len() == #{expected.length});
        #{asserts}
    }
  RT
end
tests.concat(stream_checks)

# Compare namespace-aware XPath string queries against Nokogiri 1.19.7.
ns_query_doc = "<r xmlns='urn:a' xmlns:b='urn:b' plain='1' b:tag='root' xml:lang='en'>" \
               "<item id='1'/><b:item id='2' b:tag='hot coal'/>" \
               "<sub xmlns=''><item id='3'/><b:item id='4' xmlns:b='urn:c' b:tag='shadow'/></sub>" \
               "<b:item id='5'>leaf<!--c-->end</b:item></r>"
ns_qdom = Nokogiri::XML(ns_query_doc) { |cfg| cfg.strict.nonet }
ns_sub = ns_qdom.root.element_children[2]
ns_map = { "a" => "urn:a", "b" => "urn:b", "c" => "urn:c" }
ns_xpath_cases = [
  [ns_qdom, "None", "//item", ns_map],
  [ns_qdom, "None", "//a:item", ns_map],
  [ns_qdom, "None", "//b:item", ns_map],
  [ns_qdom, "None", "//c:item", ns_map],
  [ns_qdom, "None", "//b:*", ns_map],
  [ns_qdom, "None", "//*", ns_map],
  [ns_qdom, "None", "//b:item[@b:tag=\"hot coal\"]", ns_map],
  [ns_qdom, "None", "//*[@xml:lang=\"en\"]", {}],
  [ns_qdom, "None", "//a:r[@plain=\"1\"]/b:item[@id]", ns_map],
  [ns_qdom, "None", "//sub/item", ns_map],
  [ns_qdom, "None", "//sub/c:*[@c:tag]", ns_map],
  [ns_sub, "Some(3)", "./item", ns_map],
  [ns_sub, "Some(3)", ".//c:item[@c:tag='shadow']", ns_map],
  [ns_sub, "Some(3)", "/a:r/b:item", ns_map],
  [ns_sub, "Some(3)", "c:*[@c:tag]", ns_map],
  [ns_qdom, "None", "//a:item | //b:item", ns_map],
  [ns_qdom, "None", "//sub/item | //sub/c:item", ns_map],
  [ns_qdom, "None", "//b:item[1]", ns_map],
  [ns_qdom, "None", "//b:item[2]", ns_map],
  [ns_qdom, "None", "//b:item[last()]", ns_map],
  [ns_qdom, "None", "//b:item[@b:tag][1]", ns_map],
  [ns_qdom, "None", "//b:item[2][@b:tag]", ns_map],
  [ns_qdom, "None", "//b:item[contains(@b:tag, 'coal')]", ns_map],
  [ns_qdom, "None", "//b:item[starts-with(@b:tag, 'hot')]", ns_map],
  [ns_qdom, "None", "//b:item[contains(@b:tag, '')]", ns_map],
  [ns_qdom, "None", "//b:item[not(@b:tag)]", ns_map],
  [ns_qdom, "None", "//b:item[not(@b:tag='hot coal')]", ns_map],
  [ns_qdom, "None", "//b:item[not(contains(@b:tag, 'hot'))]", ns_map],
  [ns_qdom, "None", "//b:item[text()]", ns_map],
  [ns_qdom, "None", "//b:item[text()='end']", ns_map],
  [ns_qdom, "None", "//b:item[contains(text(), 'leaf')]", ns_map],
  [ns_qdom, "None", "//b:item[contains(text(), 'end')]", ns_map],
  [ns_qdom, "None", "//b:item[not(text())]", ns_map],
  [ns_qdom, "None", "//b:item[starts-with(text(), 'l')]", ns_map],
]
ns_xpath_checks = ns_xpath_cases.map do |ctx, ctx_rt, expr, map|
  expected_locals = ctx.xpath(expr, map).map { |el| [el.name, el["id"] || ""] }
  binds = map.map { |k, v| "bs.push((Vec::from(#{bytes(k)}), Vec::from(#{bytes(v)})));" }.join(" ")
  asserts = expected_locals.each_with_index.map do |(local, id_val), idx|
    id_part = id_val.empty? ? "" : " && rows[h#{idx}].4.len() > 0 && rows[h#{idx}].4[0].2.as_slice() == #{bytes(id_val)}"
    "let h#{idx} = hits[#{idx}]; assert!(h#{idx} < rows.len() && rows[h#{idx}].3.as_slice() == #{bytes(local)}#{id_part});"
  end.join(" ")
  <<~CHECK
    {
        let mut bs: Vec<(Vec<u8>, Vec<u8>)> = Vec::new();
        #{binds}
        let Some(hits) = xml::query_xpath_ns(&rows, #{ctx_rt}, #{bytes(expr)}, &bs) else { panic!() };
        assert!(hits.len() == #{expected_locals.length});
        #{asserts}
    }
  CHECK
end
tests << <<~RT
  #[test]
  fn compiled_xpath_ns_matches_nokogiri() {
      let Some(rows) = xml::parse_dom_ns(#{bytes(ns_query_doc)}) else { panic!() };
      #{ns_xpath_checks.join("\n")}
  }
RT

# Differential W3C Canonical XML 1.0 (C14N 1.0) byte-for-byte checks against Nokogiri / libxml2.
c14n_cases = [
  "<?xml version='1.0' encoding='UTF-8'?><a/>",
  "<?pi data?><r><b/>text &amp; &lt;&gt;\"&#xD;&#xA;&#x9;</r><?pi2?>",
  "<!--c1--><r><!--c2--><a/></r><!--c3-->",
  "<r b='2' a='1' c='&quot;&#x9;&#xA;&#xD;&lt;&gt;&amp;'/>",
  "<r><![CDATA[<&>\"'\r\n]]></r>",
  "<r xmlns:b='urn:b' xmlns:a='urn:a' xmlns='urn:def' b:k='1' a:k='2' z='3' a='4'><child xmlns='urn:def' xmlns:a='urn:a' xmlns:c='urn:c'/></r>",
  "<r xmlns='urn:def'><a xmlns=''><b xmlns=''/></a></r>",
  "<r xmlns:p='urn:1' xmlns:q='urn:2'><a p:y='1' q:x='2' p:x='3' z='4'/></r>",
  "<r xmlns=''><a/></r>",
  "<r xml:lang='en' b='1' a='2'/>",
  "<r xmlns:a='urn:2' xmlns:b='urn:1' a:k='1' b:k='2'/>",
  "<r xmlns:xml='http://www.w3.org/XML/1998/namespace'/>",
  "<r><?pi?><?pi  a b ?><?pi\tx?></r>",
  "<r xmlns:b='urn:1' xmlns:a='urn:2' 產='1' 茶='2' a='3'><c xmlns:b='urn:2'><d xmlns:b='urn:1'/></c><e xmlns:p='urn:9' p:x='1'/><f xmlns:p='urn:9'/></r>",
]
c14n_checks = c14n_cases.flat_map do |sample|
  doc = Nokogiri::XML(sample) { |cfg| cfg.strict.nonet }
  [false, true].map do |wc|
    expected = doc.canonicalize(Nokogiri::XML::XML_C14N_1_0, nil, wc)
    <<~CHECK
      {
          let Some(got) = xml::canonicalize_xml(#{bytes(sample)}, #{wc}) else { panic!() };
          assert!(got.as_slice() == #{bytes(expected)});
          let Some(again) = xml::canonicalize_xml(&got, #{wc}) else { panic!() };
          assert!(again.as_slice() == got.as_slice());
      }
    CHECK
  end
end
tests << <<~RT
  #[test]
  fn canonical_xml_matches_nokogiri() {
      #{c14n_checks.join("\n")}
  }
RT

# Differential W3C Exclusive Canonical XML 1.0 (xml-exc-c14n) checks against Nokogiri / libxml2.
exc_c14n_cases = [
  ["<r xmlns:a='urn:a' xmlns:b='urn:b'><a:x b:k='1'/><y/></r>", []],
  ["<r xmlns:a='urn:a' xmlns:b='urn:b'><a:x/><y/></r>", ["b"]],
  ["<r xmlns='urn:def' xmlns:a='urn:a'><child><a:leaf/></child></r>", []],
  ["<r xmlns='urn:def' xmlns:a='urn:a'><a:x xmlns=''><b/></a:x></r>", []],
  ["<r xmlns='urn:def' xmlns:a='urn:a'><a:x xmlns=''><b/></a:x></r>", ["#default"]],
  ["<r xmlns:a='urn:a' xmlns:b='urn:b'><c xmlns:a='urn:a2'><a:d/></c></r>", []],
  ["<r xmlns:a='urn:a' xmlns:b='urn:b'><a:x xmlns:b='urn:b2'><y/></a:x></r>", ["b"]],
  ["<r xmlns:a='urn:a'><x a:k='1'><y a:k='2'/></x></r>", []],
  ["<r xmlns:a='urn:a' xmlns:b='urn:b' xml:lang='en'><a:x/></r>", []],
  ["<r xmlns:unused='urn:u'><a xmlns:unused2='urn:u2'/></r>", []],
  ["<!--c1--><r xmlns:a='urn:a' xmlns:b='urn:b'><!--c2--><a:x/></r><!--c3-->", []],
  ["<a:r xmlns='urn:def' xmlns:a='urn:a'><b/></a:r>", []],
  ["<a:r xmlns='urn:def' xmlns:a='urn:a'><b/></a:r>", ["#default"]],
]
exc_c14n_checks = exc_c14n_cases.flat_map do |sample, inc|
  doc = Nokogiri::XML(sample) { |cfg| cfg.strict.nonet }
  inc_arg = inc.empty? ? nil : inc
  inc_setup = inc.map { |p| "inc.push(Vec::from(#{bytes(p)}));" }.join(" ")
  [false, true].map do |wc|
    expected = doc.canonicalize(Nokogiri::XML::XML_C14N_EXCLUSIVE_1_0, inc_arg, wc)
    <<~CHECK
      {
          let mut inc: Vec<Vec<u8>> = Vec::new();
          #{inc_setup}
          let Some(got) = xml::canonicalize_exc_xml(#{bytes(sample)}, &inc, #{wc}) else { panic!() };
          assert!(got.as_slice() == #{bytes(expected)});
          let Some(again) = xml::canonicalize_exc_xml(&got, &inc, #{wc}) else { panic!() };
          assert!(again.as_slice() == got.as_slice());
      }
    CHECK
  end
end
tests << <<~RT
  #[test]
  fn exclusive_canonical_xml_matches_nokogiri() {
      #{exc_c14n_checks.join("\n")}
  }
RT

# Differential Subtree Canonical XML 1.0 & Exclusive Subtree C14N checks against Nokogiri / libxml2.
subtree_c14n_cases = [
  ["<root xmlns='urn:def' xmlns:a='urn:a' xmlns:b='urn:b' xml:lang='en' xml:space='preserve' xml:id='r0'><wrap xml:lang='fr'><sub a:k='1' xmlns:c='urn:c'>hi<!--cm--><child xmlns='' b:k='2'/></sub></wrap></root>", "//*[local-name()='sub']", []],
  ["<root xmlns='urn:def' xmlns:a='urn:a' xmlns:b='urn:b' xml:lang='en' xml:id='r0'><wrap xml:lang='fr'><sub a:k='1'>hi<!--cm--><child xmlns='' b:k='2'/></sub></wrap></root>", "//*[local-name()='sub']", ["b"]],
  ["<root xmlns='urn:def' xmlns:a='urn:a' xmlns:b='urn:b' xml:lang='en'><wrap xml:lang='fr'><sub a:k='1'>hi<child xmlns='' b:k='2'/></sub></wrap></root>", "//*[local-name()='sub']", ["b", "#default"]],
  ["<root xmlns='urn:def' xmlns:a='urn:a'><mid xmlns=''><sub xml:lang='de'><a:child/></sub></mid></root>", "//*[local-name()='sub']", []],
  ["<root xmlns='urn:def' xmlns:a='urn:a'><mid xmlns=''><sub xml:lang='de'><child/></sub></mid></root>", "//*[local-name()='sub']", ["#default"]],
  ["<root xmlns:p='urn:p' xml:lang='ja' xml:base='http://example.org/'><sub p:x='1'><!--c--><p:leaf/></sub></root>", "//*[local-name()='sub']", ["p"]],
]
subtree_c14n_checks = subtree_c14n_cases.flat_map do |sample, xpath, inc|
  doc = Nokogiri::XML(sample) { |cfg| cfg.strict.nonet }
  target = doc.at_xpath(xpath)
  raise "Missing subtree target for #{xpath}" unless target
  inc_arg = inc.empty? ? nil : inc
  inc_setup = inc.map { |p| "inc.push(Vec::from(#{bytes(p)}));" }.join(" ")
  [false, true].map do |wc|
    exp_inc = target.canonicalize(Nokogiri::XML::XML_C14N_1_0, nil, wc)
    exp_exc = target.canonicalize(Nokogiri::XML::XML_C14N_EXCLUSIVE_1_0, inc_arg, wc)
    <<~CHECK
      {
          let Some(rows) = xml::parse_dom(#{bytes(sample)}) else { panic!() };
          let Some(hits) = xml::query_xpath(&rows, None, b"//sub") else { panic!() };
          assert!(hits.len() == 1);
          let idx = hits[0];
          let Some(got_inc) = xml::canonicalize_subtree_dom(&rows, idx, #{wc}) else { panic!() };
          assert!(got_inc.as_slice() == #{bytes(exp_inc)});
          let mut inc: Vec<Vec<u8>> = Vec::new();
          #{inc_setup}
          let Some(got_exc) = xml::canonicalize_exc_subtree_dom(&rows, idx, &inc, #{wc}) else { panic!() };
          assert!(got_exc.as_slice() == #{bytes(exp_exc)});
      }
    CHECK
  end
end
tests << <<~RT
  #[test]
  fn subtree_canonical_xml_matches_nokogiri() {
      #{subtree_c14n_checks.join("\n")}
  }
RT

Dir.mktmpdir("reader_", ROOT) do |dir|
  Dir.mkdir(File.join(dir, "src"))
  Dir.mkdir(File.join(dir, "proofs"))
  File.write(File.join(dir, "proofs/Lib.antt"), <<~ANTT)
    from RattleGenerated.Prelude use ThisTarget
    mod proofs ⦃this_target : ThisTarget⦄ where
    pub from Rattle.core.specs.Lemmas.Auto use auto as default_tactic
  ANTT
  File.write(File.join(dir, "src/lib.rt"), "#[cfg(test)]\nmod tests;\n")
  File.write(File.join(dir, "src/tests.rt"), tests.join("\n"))
  File.write(File.join(dir, "BUILD.bazel"), <<~BUILD)
    load("@rattle//bazel:rules.bzl", "rattle_library", "rattle_test")
    rattle_library(name = "reader", deps = ["//xml", "@rattle//library/std"])
    rattle_test(name = "reader_test", crate = ":reader", size = "small")
  BUILD
  system(bazel, "test", "//#{File.basename(dir)}:reader_test", "--nocache_test_results",
         chdir: ROOT, exception: true)
end
puts "PASS Nokogiri #{Nokogiri::VERSION} matched #{count} events, #{attributes} attributes and #{invalid.size} rejections"
puts "PASS matched #{nodes} DOM content nodes and #{outcomes.length} token sequences (#{outcomes.count("1")} accepted, all serialized and round-tripped)"
puts "PASS matched #{plans.length} compiled two-step paths, #{query_total} CSS/XPath strings, #{ns_xpath_cases.length} namespaced XPaths, #{ns_cases.length} XML Namespaces 1.0 cases, #{c14n_checks.length} C14N 1.0 outputs, #{exc_c14n_checks.length} Exclusive C14N 1.0 outputs, #{subtree_c14n_checks.length} Subtree C14N/ExcC14N outputs, and #{samples.length} 1-byte streaming docs"
