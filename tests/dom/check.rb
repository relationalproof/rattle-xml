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
ser_out = run!(*compat, File.join(__dir__, "serialize_ns.rb"))
ser_lines = ser_out.lines
ser_count = 0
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
  else
    idx += 1
  end
end
abort "Expected #{ser_sources.length} serialized docs, got #{ser_count}" unless ser_count == ser_sources.length
abort "Missing PASS_NS marker" unless ser_out.include?("PASS_NS 7\n")
abort "Missing PASS_EVENTS marker" unless ser_out.include?("PASS_EVENTS 7\n")
puts "PASS #{ser_count} serialized round-trips verified in CRuby/Nokogiri, XML Namespaces 1.0 resolution/queries, and streaming events"

rejected = run!(*compat, File.join(__dir__, "reject.rb"))
expected_errors = "invalid\n" * 15 + "unsupported\n" * 4 + "option\n" * 2 + "type\nfrozen\n"
expected_errors += "css\n" * 13 + "xpath\n" * 13 + "type\noption\noption\n"
expected_errors += "option\noption\ntype\ntype\ntype\n"
unless rejected == expected_errors
  abort "Unexpected rejection or freeze results\n#{rejected}"
end
puts "PASS rejected token offsets, unsupported operations and selectors, options, types and read-only nodes"
