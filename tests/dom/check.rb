require "open3"
require "rbconfig"
require "nokogiri"

root = File.expand_path("../..", __dir__)
vm = File.join(root, "build/rattleruby-xml")
compat = [vm, "-I", File.join(root, "compat/lib")]

def run!(*cmd)
  out, err, status = Open3.capture3(*cmd)
  abort "#{cmd.last} failed (#{status})\n#{err}" unless status.success?
  out
end

def compare!(compat, file)
  script = File.join(__dir__, file)
  expected = run!(RbConfig.ruby, script)
  actual = run!(*compat, "-r", "rattle_xml", script)
  unless actual == expected
    i = expected.lines.zip(actual.lines).index { |a, b| a != b } || expected.lines.size
    abort "#{file} mismatch at line #{i + 1}: expected #{expected.lines[i].inspect}, got #{actual.lines[i].inspect}"
  end
  expected.lines
end

def dom_signature(doc)
  sig = []
  queue = [doc]
  until queue.empty?
    node = queue.shift
    attrs = node.element? ? node.attribute_nodes.map { |a| [a.name, a.value] } : []
    sig << [node.type, node.name, node.element? || node.document? ? nil : node.content, attrs]
    node.children.each { |child| queue << child }
  end
  sig
end

nodes = compare!(compat, "compare.rb").grep(/^Nokogiri::XML::/).length
puts "PASS RattleRuby and CRuby/Nokogiri agree on #{nodes} DOM nodes"
queries = compare!(compat, "query.rb").grep(/^query /).length
puts "PASS #{queries} CSS and XPath queries, first hits and node identity"

ser_sources = [
  "<!--before--><茶 id='1' 產地='台灣 &amp; 日本'>水<b/>冰<c>子</c><!--註--></茶><!--after-->",
  "<r><a x='&#x1F331;'/><b>one<![CDATA[<&amp;]]>two</b><a/></r>",
  "<r><x><x><x a='&#9;&#10;&#13;\"'/></x></x><x>\r\n&amp;&#13;</x></r>",
  "<root/>",
  "\uFEFF<?xml version='1.0' encoding='UTF-8'?><?go  x &amp; y ?><r>hi<?empty?></r>",
  "<n>" * 64 + "ok" + "</n>" * 64,
]
c14n_sources = [
  "<?xml version='1.0' encoding='UTF-8'?><r xmlns:a='urn:2' xmlns:b='urn:1' a:k='1' b:k='2' z='3' a='4'/>",
  "<?pi a?><!--c1--><r xmlns='urn:def'><!--c2--><c xmlns='urn:def'><d xmlns=''/></c><![CDATA[<&>]]></r><!--c3--><?pi2?>",
  "<茶 產='1' a='2'><水/></茶>",
]
exc_c14n_cases = [
  ["<r xmlns:a='urn:a' xmlns:b='urn:b'><a:c/></r>", nil],
  ["<r xmlns:a='urn:a' xmlns:b='urn:b'><a:c/></r>", ["b"]],
  ["<p:r xmlns='urn:def' xmlns:p='urn:p'><c/></p:r>", nil],
  ["<p:r xmlns='urn:def' xmlns:p='urn:p'><c/></p:r>", ["#default"]],
  ["<r xmlns:a='urn:a' xmlns:b='urn:b'><!--c--><c a:x='1'><b:d/></c></r>", nil],
]
subtree_cases = [
  ["<root xmlns='urn:def' xmlns:a='urn:a' xmlns:b='urn:b' xml:lang='en' xml:space='preserve' xml:id='r0'><wrap xml:lang='fr' xml:base='http://ex.org/'><sub a:k='1' xmlns:c='urn:c'>hi<!--cm--><child xmlns='' b:k='2'/></sub></wrap></root>", nil],
  ["<root xmlns='urn:def' xmlns:a='urn:a' xmlns:b='urn:b' xml:lang='en'><wrap xml:lang='fr'><sub a:k='1'>hi<!--cm--><child xmlns='' b:k='2'/></sub></wrap></root>", ["b", "#default"]],
  ["<root xmlns='urn:def' xmlns:a='urn:a'><mid xmlns=''><sub xml:lang='de'><child/></sub></mid></root>", ["#default"]],
  ["<root xmlns:p='urn:p' xml:lang='ja' xml:base='http://example.org/'><sub p:x='1'><!--c--><p:leaf/></sub></root>", ["p"]],
]
ser_out = run!(*compat, File.join(__dir__, "serialize_ns.rb"))
ser_lines = ser_out.lines
ser_count = 0
c14n_count = 0
exc_c14n_count = 0
sub_c14n_count = 0
idx = 0
while idx < ser_lines.length
  line = ser_lines[idx]
  if line.start_with?("SERIALIZED ")
    _, doc_i, byte_len = line.strip.split(" ")
    doc_i = doc_i.to_i
    byte_len = byte_len.to_i
    idx += 1
    body = +""
    while body.bytesize < byte_len && idx < ser_lines.length
      body << ser_lines[idx]
      idx += 1
    end
    body = body.chomp("\n") if body.bytesize > byte_len
    orig = Nokogiri::XML(ser_sources[doc_i]) { |cfg| cfg.strict.nonet }
    re = Nokogiri::XML(body) { |cfg| cfg.strict.nonet }
    unless dom_signature(orig) == dom_signature(re)
      abort "Serialized doc #{doc_i} diverged under CRuby/Nokogiri:\n#{body}"
    end
    ser_count += 1
  elsif line.start_with?("C14N ")
    _, doc_i, wc_flag, byte_len = line.strip.split(" ")
    doc_i = doc_i.to_i
    wc = wc_flag == "1"
    byte_len = byte_len.to_i
    idx += 1
    body = +""
    while body.bytesize < byte_len && idx < ser_lines.length
      body << ser_lines[idx]
      idx += 1
    end
    body = body.chomp("\n") if body.bytesize > byte_len
    expected_c14n = Nokogiri::XML(c14n_sources[doc_i]) { |cfg| cfg.strict.nonet }
      .canonicalize(Nokogiri::XML::XML_C14N_1_0, nil, wc)
    unless body == expected_c14n
      abort "C14N doc #{doc_i} (with_comments=#{wc}) diverged:\nexpected: #{expected_c14n.inspect}\ngot:      #{body.inspect}"
    end
    c14n_count += 1
  elsif line.start_with?("EXC_C14N ")
    _, case_i, wc_flag, byte_len = line.strip.split(" ")
    case_i = case_i.to_i
    wc = wc_flag == "1"
    byte_len = byte_len.to_i
    idx += 1
    body = +""
    while body.bytesize < byte_len && idx < ser_lines.length
      body << ser_lines[idx]
      idx += 1
    end
    body = body.chomp("\n") if body.bytesize > byte_len
    src, inc = exc_c14n_cases[case_i]
    expected_exc = Nokogiri::XML(src) { |cfg| cfg.strict.nonet }
      .canonicalize(Nokogiri::XML::XML_C14N_EXCLUSIVE_1_0, inc, wc)
    unless body == expected_exc
      abort "EXC_C14N case #{case_i} (with_comments=#{wc}) diverged:\nexpected: #{expected_exc.inspect}\ngot:      #{body.inspect}"
    end
    exc_c14n_count += 1
  elsif line.start_with?("SUB_C14N ")
    _, case_i, kind, wc_flag, byte_len = line.strip.split(" ")
    case_i = case_i.to_i
    wc = wc_flag == "1"
    byte_len = byte_len.to_i
    idx += 1
    body = +""
    while body.bytesize < byte_len && idx < ser_lines.length
      body << ser_lines[idx]
      idx += 1
    end
    body = body.chomp("\n") if body.bytesize > byte_len
    src, inc = subtree_cases[case_i]
    el = Nokogiri::XML(src) { |cfg| cfg.strict.nonet }.at_xpath("//*[local-name()='sub']")
    expected_sub = if kind == "inc"
                     el.canonicalize(Nokogiri::XML::XML_C14N_1_0, nil, wc)
                   else
                     el.canonicalize(Nokogiri::XML::XML_C14N_EXCLUSIVE_1_0, inc, wc)
                   end
    unless body == expected_sub
      abort "SUB_C14N case #{case_i} (#{kind}, with_comments=#{wc}) diverged:\nexpected: #{expected_sub.inspect}\ngot:      #{body.inspect}"
    end
    sub_c14n_count += 1
  else
    idx += 1
  end
end
abort "Expected #{ser_sources.length} serialized docs, got #{ser_count}" unless ser_count == ser_sources.length
abort "Expected #{c14n_sources.length * 2} C14N outputs, got #{c14n_count}" unless c14n_count == c14n_sources.length * 2
abort "Expected #{exc_c14n_cases.length * 2} Exclusive C14N outputs, got #{exc_c14n_count}" unless exc_c14n_count == exc_c14n_cases.length * 2
abort "Expected #{subtree_cases.length * 4} Subtree C14N outputs, got #{sub_c14n_count}" unless sub_c14n_count == subtree_cases.length * 4
abort "Missing PASS_NS marker" unless ser_out.include?("PASS_NS 7\n")
abort "Missing PASS_EVENTS marker" unless ser_out.include?("PASS_EVENTS 7\n")
abort "Missing PASS_C14N marker" unless ser_out.include?("PASS_C14N 3\n")
abort "Missing PASS_EXC_C14N marker" unless ser_out.include?("PASS_EXC_C14N 5\n")
abort "Missing PASS_SUB_C14N marker" unless ser_out.include?("PASS_SUB_C14N 4\n")
puts "PASS #{ser_count} serialized round-trips, #{c14n_count} C14N 1.0, #{exc_c14n_count} Exclusive C14N 1.0, and #{sub_c14n_count} Subtree C14N outputs verified in CRuby/Nokogiri, XML Namespaces 1.0 resolution/queries, and streaming events"

rejected = run!(*compat, File.join(__dir__, "reject.rb"))
expected_errors = "invalid\n" * 15 + "unsupported\n" * 4 + "option\n" * 2 + "type\nfrozen\n"
expected_errors += "css\n" * 19 + "xpath\n" * 17 + "type\noption\noption\n"
expected_errors += "option\noption\ntype\ntype\ntype\nunsupported\noption\ntype\n"
expected_errors += "unsupported\ntype\ntype\ntype\n" + "unsupported\n" * 2 + "option\ntype\n"
unless rejected == expected_errors
  abort "Unexpected rejection or freeze results\n#{rejected}"
end
puts "PASS rejected token offsets, unsupported operations and selectors, options, types and read-only nodes"
