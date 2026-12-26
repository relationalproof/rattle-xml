require "rattle_xml"

# 1. Verified DOM serialization round-trips (printed for CRuby/Nokogiri verification).
docs = [
  "<!--before--><茶 id='1' 產地='台灣 &amp; 日本'>水<b/>冰<c>子</c><!--註--></茶><!--after-->",
  "<r><a x='&#x1F331;'/><b>one<![CDATA[<&amp;]]>two</b><a/></r>",
  "<r><x><x><x a='&#9;&#10;&#13;\"'/></x></x><x>\r\n&amp;&#13;</x></r>",
  "<root/>",
  "\uFEFF<?xml version='1.0' encoding='UTF-8'?><?go  x &amp; y ?><r>hi<?empty?></r>",
  "<n>" * 64 + "ok" + "</n>" * 64,
]

docs.each_with_index do |src, idx|
  doc = Nokogiri.XML(src)
  xml = doc.to_xml
  raise "serialize helper mismatch" unless xml == RattleXML.serialize(doc)
  reparsed = Nokogiri.XML(xml)
  raise "round-trip mismatch #{idx}" unless reparsed.to_xml == xml
  puts "SERIALIZED #{idx} #{xml.bytesize}"
  puts xml
end

# 2. Verified XML Namespaces 1.0 resolution and namespace-aware queries.
ns_src = "<r xmlns='urn:a' xmlns:b='urn:b' plain='1' b:tag='root' xml:lang='en'>" +
  "<item id='1'/>" +
  "<b:item id='2' b:tag='hot cold'/>" +
  "<sub xmlns=''>" +
  "<item id='3'/>" +
  "<b:item id='4' xmlns:b='urn:c' b:tag='shadow'/>" +
  "</sub>" +
  "<b:item id='5'>leaf<!--c-->end</b:item>" +
  "<?pi data?>" +
  "</r>"
ns_doc = RattleXML.parse_ns(ns_src)
raise "ns_doc not frozen" unless ns_doc.frozen? && ns_doc.root.frozen? && ns_doc.root.attributes.frozen?
raise "root ns" unless ns_doc.root.namespace_uri == "urn:a" && ns_doc.root.local_name == "r"
raise "plain attr no ns" unless ns_doc.root.attr(nil, "plain") == "1"
raise "prefixed attr ns" unless ns_doc.root.attr("urn:b", "tag") == "root"
raise "xml:lang ns" unless ns_doc.root.attr("http://www.w3.org/XML/1998/namespace", "lang") == "en"
raise "xmlns stripped" unless ns_doc.root.attributes.length == 3

children = ns_doc.root.element_children
raise "item1 default ns" unless children[0].namespace_uri == "urn:a" && children[0].local_name == "item"
raise "item2 prefix ns" unless children[1].namespace_uri == "urn:b" && children[1].local_name == "item"
sub = children[2]
raise "sub unbound default" unless sub.namespace_uri.nil? && sub.local_name == "sub"
raise "item3 unbound default" unless sub.element_children[0].namespace_uri.nil?
raise "item4 shadowed prefix" unless sub.element_children[1].namespace_uri == "urn:c"
raise "item4 shadowed attr" unless sub.element_children[1].attr("urn:c", "tag") == "shadow"
raise "item5 restored prefix" unless children[3].namespace_uri == "urn:b"

# select_ns queries (root + branch contexts).
h_b = ns_doc.select_ns([[true, "urn:b", "item", []]])
raise "select urn:b item" unless h_b.map { |n| n.attr(nil, "id") } == ["2", "5"]

h_any = ns_doc.select_ns([[true, :any, "item", []]])
raise "select any item" unless h_any.map { |n| n.attr(nil, "id") } == ["1", "2", "3", "4", "5"]

h_none = ns_doc.select_ns([[true, nil, "item", []]])
raise "select no-ns item" unless h_none.map { |n| n.attr(nil, "id") } == ["3"]

h_word = ns_doc.select_ns([[true, "urn:b", "item", [["urn:b", "tag", :word, "hot"]]]])
raise "select word attr" unless h_word.map { |n| n.attr(nil, "id") } == ["2"]

h_branch = sub.select_ns([[false, "urn:c", "item", [["urn:c", "tag", :equal, "shadow"]]]])
raise "select branch" unless h_branch.length == 1 && h_branch[0].equal?(sub.element_children[1])
raise "select_ns result frozen" unless h_b.frozen?

# Verified namespaced XPath string queries (matching XPath 1.0 / Nokogiri).
ns_map = { "a" => "urn:a", "b" => "urn:b", "c" => "urn:c" }
raise "xpath_ns no-ns" unless ns_doc.xpath("//item", ns_map).map { |n| n.attr(nil, "id") } == ["3"]
raise "xpath_ns a:item" unless ns_doc.xpath("//a:item", ns_map).map { |n| n.attr(nil, "id") } == ["1"]
raise "xpath_ns b:*" unless ns_doc.xpath("//b:*", ns_map).map { |n| n.attr(nil, "id") } == ["2", "5"]
raise "xpath_ns xml:lang" unless ns_doc.at_xpath("//*[@xml:lang='en']").equal?(ns_doc.root)
raise "xpath_ns branch" unless sub.at_xpath("./c:item[@c:tag='shadow']", ns_map).equal?(sub.element_children[1])
raise "xpath_ns abs from branch" unless sub.xpath("/a:r/b:item[@id]", ns_map).map { |n| n.attr(nil, "id") } == ["2", "5"]
raise "xpath_ns union" unless ns_doc.xpath("//b:item | //a:item | //sub/item", ns_map).map { |n| n.attr(nil, "id") } == ["1", "2", "3", "5"]
raise "xpath_ns pos 1" unless ns_doc.xpath("//b:item[1]", ns_map).map { |n| n.attr(nil, "id") } == ["2"]
raise "xpath_ns pos 2" unless ns_doc.xpath("//b:item[2]", ns_map).map { |n| n.attr(nil, "id") } == ["5"]
raise "xpath_ns last" unless ns_doc.xpath("//b:item[last()]", ns_map).map { |n| n.attr(nil, "id") } == ["5"]
raise "xpath_ns attr+pos" unless ns_doc.xpath("//b:item[@b:tag][1]", ns_map).map { |n| n.attr(nil, "id") } == ["2"]
raise "xpath_ns pos+attr miss" unless ns_doc.xpath("//b:item[2][@b:tag]", ns_map).empty?
raise "xpath_ns contains" unless ns_doc.xpath("//b:item[contains(@b:tag, 'cold')]", ns_map).map { |n| n.attr(nil, "id") } == ["2"]
raise "xpath_ns starts-with" unless ns_doc.xpath("//b:item[starts-with(@b:tag, 'hot')]", ns_map).map { |n| n.attr(nil, "id") } == ["2"]
raise "xpath_ns not attr" unless ns_doc.xpath("//b:item[not(@b:tag)]", ns_map).map { |n| n.attr(nil, "id") } == ["5"]
raise "xpath_ns not attr eq" unless ns_doc.xpath("//b:item[not(@b:tag='hot cold')]", ns_map).map { |n| n.attr(nil, "id") } == ["5"]
raise "xpath_ns text" unless ns_doc.xpath("//b:item[text()]", ns_map).map { |n| n.attr(nil, "id") } == ["5"]
raise "xpath_ns text eq" unless ns_doc.xpath("//b:item[text()='end']", ns_map).map { |n| n.attr(nil, "id") } == ["5"]
raise "xpath_ns not text" unless ns_doc.xpath("//b:item[not(text())]", ns_map).map { |n| n.attr(nil, "id") } == ["2"]
begin
  ns_doc.xpath("//missing:item", ns_map)
  raise "accepted unbound XPath prefix"
rescue Nokogiri::XML::XPath::SyntaxError
  # expected
end

# Rejected XML Namespaces 1.0 documents.
bad_ns = [
  "<p:r/>",
  "<r p:a='1'/>",
  "<r xmlns:p=''/>",
  "<r xmlns:xml='urn:wrong'/>",
  "<r xmlns:xmlns='urn:x'/>",
  "<r xmlns:a='urn:same' xmlns:b='urn:same' a:k='1' b:k='2'/>",
  "<r><?a:b data?></r>",
]
bad_ns.each_with_index do |src, idx|
  begin
    RattleXML.parse_ns(src)
    raise "accepted bad namespace doc #{idx}"
  rescue RattleXML::NamespaceError
    # expected
  end
end
puts "PASS_NS #{bad_ns.length}"

# 3. Verified streaming events API.
evs = RattleXML.events("\uFEFF<?xml version='1.0'?><!--c--><r a='1'>hi<![CDATA[x]]><b/><?p d?></r>")
raise "events not frozen" unless evs.frozen? && evs[0].frozen?
kinds = evs.map { |e| e[0] }
raise "event kinds" unless kinds == [:comment, :start_element, :text, :cdata, :empty_element, :pi, :end_element]
raise "start attrs" unless evs[1][1] == "r" && evs[1][2] == [["a", "1"]]
raise "pi fields" unless evs[5][1] == "p" && evs[5][2] == "d"

begin
  RattleXML.events("<a></b>")
  raise "accepted malformed events"
rescue Nokogiri::XML::SyntaxError => e
  raise "wrong event offset: #{e.message}" unless e.message == "invalid or unsupported XML at byte 3"
end
puts "PASS_EVENTS #{evs.length}"

# 4. Verified Canonical XML 1.0 (C14N 1.0) output (compared byte-for-byte in CRuby/Nokogiri).
c14n_docs = [
  "<?xml version='1.0' encoding='UTF-8'?><r xmlns:a='urn:2' xmlns:b='urn:1' a:k='1' b:k='2' z='3' a='4'/>",
  "<?pi a?><!--c1--><r xmlns='urn:def'><!--c2--><c xmlns='urn:def'><d xmlns=''/></c><![CDATA[<&>]]></r><!--c3--><?pi2?>",
  "<茶 產='1' a='2'><水/></茶>",
]
c14n_docs.each_with_index do |src, idx|
  doc = Nokogiri.XML(src)
  c0 = doc.canonicalize
  raise "canonicalize helper mismatch #{idx}" unless c0 == RattleXML.canonicalize(doc)
  c1 = doc.canonicalize(Nokogiri::XML::XML_C14N_1_0, nil, true)
  raise "canonicalize comments helper mismatch #{idx}" unless c1 == RattleXML.canonicalize(doc, true)
  puts "C14N #{idx} 0 #{c0.bytesize}"
  puts c0
  puts "C14N #{idx} 1 #{c1.bytesize}"
  puts c1
end
begin
  Nokogiri.XML("<a:b/>").canonicalize
  raise "accepted unbound namespace in canonicalize"
rescue RattleXML::NamespaceError
  # expected
end
puts "PASS_C14N #{c14n_docs.length}"

# 5. Verified Exclusive Canonical XML 1.0 (xml-exc-c14n) output (compared byte-for-byte in CRuby/Nokogiri).
exc_c14n_cases = [
  ["<r xmlns:a='urn:a' xmlns:b='urn:b'><a:c/></r>", nil],
  ["<r xmlns:a='urn:a' xmlns:b='urn:b'><a:c/></r>", ["b"]],
  ["<p:r xmlns='urn:def' xmlns:p='urn:p'><c/></p:r>", nil],
  ["<p:r xmlns='urn:def' xmlns:p='urn:p'><c/></p:r>", ["#default"]],
  ["<r xmlns:a='urn:a' xmlns:b='urn:b'><!--c--><c a:x='1'><b:d/></c></r>", nil],
]
exc_c14n_cases.each_with_index do |(src, inc), idx|
  doc = Nokogiri.XML(src)
  e0 = doc.canonicalize(Nokogiri::XML::XML_C14N_EXCLUSIVE_1_0, inc, false)
  raise "canonicalize_exc helper mismatch #{idx}" unless e0 == RattleXML.canonicalize_exc(doc, inc, false)
  e1 = doc.canonicalize(Nokogiri::XML::XML_C14N_EXCLUSIVE_1_0, inc, true)
  raise "canonicalize_exc comments helper mismatch #{idx}" unless e1 == RattleXML.canonicalize_exc(doc, inc, true)
  puts "EXC_C14N #{idx} 0 #{e0.bytesize}"
  puts e0
  puts "EXC_C14N #{idx} 1 #{e1.bytesize}"
  puts e1
end
begin
  Nokogiri.XML("<a:b/>").canonicalize(Nokogiri::XML::XML_C14N_EXCLUSIVE_1_0)
  raise "accepted unbound namespace in exclusive canonicalize"
rescue RattleXML::NamespaceError
  # expected
end
puts "PASS_EXC_C14N #{exc_c14n_cases.length}"

# 6. Verified Subtree Canonical XML 1.0 and Exclusive Subtree C14N on Element#canonicalize.
subtree_cases = [
  ["<root xmlns='urn:def' xmlns:a='urn:a' xmlns:b='urn:b' xml:lang='en' xml:space='preserve' xml:id='r0'><wrap xml:lang='fr' xml:base='http://ex.org/'><sub a:k='1' xmlns:c='urn:c'>hi<!--cm--><child xmlns='' b:k='2'/></sub></wrap></root>", nil],
  ["<root xmlns='urn:def' xmlns:a='urn:a' xmlns:b='urn:b' xml:lang='en'><wrap xml:lang='fr'><sub a:k='1'>hi<!--cm--><child xmlns='' b:k='2'/></sub></wrap></root>", ["b", "#default"]],
  ["<root xmlns='urn:def' xmlns:a='urn:a'><mid xmlns=''><sub xml:lang='de'><child/></sub></mid></root>", ["#default"]],
  ["<root xmlns:p='urn:p' xml:lang='ja' xml:base='http://example.org/'><sub p:x='1'><!--c--><p:leaf/></sub></root>", ["p"]],
]
subtree_cases.each_with_index do |(src, inc), idx|
  el = Nokogiri.XML(src).at_xpath("//sub")
  s_inc0 = el.canonicalize(Nokogiri::XML::XML_C14N_1_0, nil, false)
  raise "subtree default canonicalize mismatch #{idx}" unless s_inc0 == el.canonicalize
  s_inc1 = el.canonicalize(Nokogiri::XML::XML_C14N_1_0, nil, true)
  s_exc0 = el.canonicalize(Nokogiri::XML::XML_C14N_EXCLUSIVE_1_0, inc, false)
  s_exc1 = el.canonicalize(Nokogiri::XML::XML_C14N_EXCLUSIVE_1_0, inc, true)
  puts "SUB_C14N #{idx} inc 0 #{s_inc0.bytesize}"
  puts s_inc0
  puts "SUB_C14N #{idx} inc 1 #{s_inc1.bytesize}"
  puts s_inc1
  puts "SUB_C14N #{idx} exc 0 #{s_exc0.bytesize}"
  puts s_exc0
  puts "SUB_C14N #{idx} exc 1 #{s_exc1.bytesize}"
  puts s_exc1
end
begin
  Nokogiri.XML("<root><a:bad/></root>").at_xpath("//*").canonicalize
  raise "accepted unbound namespace descendant in element canonicalize"
rescue RattleXML::NamespaceError
  # expected
end
puts "PASS_SUB_C14N #{subtree_cases.length}"
