require "rattle_xml"

def invalid(xml, offset)
  Nokogiri.XML(xml)
  raise "accepted invalid or unsupported document"
rescue Nokogiri::XML::SyntaxError => error
  raise error unless error.message == "invalid or unsupported XML at byte #{offset}"
  puts "invalid"
end

def unsupported
  yield
  raise "unsupported entry point succeeded"
rescue NotImplementedError
  puts "unsupported"
end

invalid("<?xml version='1.0' encoding='UTF-16'?><a/>", 0)
invalid("<!--c--><?xml version='1.0'?><a/>", 8)
invalid("<r><?XmL?></r>", 3)
invalid("<r/><?pi", 4)
invalid("<茶>水</冰>", 8)
invalid("\uFEFF<?xml?>", 3)
invalid("", 0)
invalid("<a>", 3)
invalid("<a></b>", 3)
invalid("<a/><b/>", 4)
invalid("<a x='a' x='b'/>", 0)
invalid("<a>&custom;</a>", 3)
invalid("<!DOCTYPE a><a/>", 0)
invalid("<a/>tail", 4)
invalid("<a>\x00</a>", 3)
unsupported { Nokogiri.HTML("<b/>") }
unsupported { Nokogiri::HTML4::Document.parse("<b/>") }
unsupported { Nokogiri::XML::DocumentFragment.new("<b/>") }
unsupported { Nokogiri.parse("<b/>") }

begin
  Nokogiri.XML("<a/>") { |config| config.strict }
  raise "silently ignored parser configuration"
rescue ArgumentError
  puts "option"
end
begin
  Nokogiri.XML("<a/>", "file.xml")
  raise "silently ignored extra arguments"
rescue ArgumentError
  puts "option"
end
begin
  Nokogiri.XML(nil)
  raise "non-string input"
rescue TypeError
  puts "type"
end

doc = Nokogiri.XML("<n a='v'>payload</n>")
raise "unfrozen tree" unless doc.frozen? && doc.children.frozen? && doc.root.frozen?
raise "unfrozen attributes" unless doc.root.name.frozen? && doc.root["a"].frozen?
raise "unfrozen payload" unless doc.root.children[0].content.frozen?
puts "frozen"

def reject_css(doc, selector)
  doc.css(selector)
  raise "accepted CSS #{selector}"
rescue Nokogiri::CSS::SyntaxError
  puts "css"
end

def reject_xpath(doc, selector)
  doc.at_xpath(selector)
  raise "accepted XPath #{selector}"
rescue Nokogiri::XML::XPath::SyntaxError
  puts "xpath"
end

["", "n ", "n >", "n +", "n ~", "+ n", "~ n", "n + > b", "n[", "n[foo='bar]", "n#", "n.", "n, ", ":root", "n:nth-child(2)",
 "n:", "n:first-child()", "n|q", "n\x00"].each { |s| reject_css(doc, s) }
["", "/", "//", "n/", "n///b", "//n[-1]", "//n[1a]", "//n[last(1)]", "//n[text(1)]", "//n[contains(text())]", "//n[not(text(1))]", "n||b", "@id", "//n[@a=v]",
 "//n[@a='v'", "//x:y", "n\x00"].each { |s| reject_xpath(doc, s) }

begin
  doc.at_css(nil)
  raise "accepted non-string selector"
rescue TypeError
  puts "type"
end
begin
  doc.xpath("//n", {})
  raise "ignored namespace options"
rescue ArgumentError
  puts "option"
end
begin
  doc.css("n") { true }
  raise "ignored selector block"
rescue ArgumentError
  puts "option"
end
raise "unfrozen query result" unless doc.css("n").frozen?

begin
  doc.to_xml(indent: 2)
  raise "ignored to_xml options"
rescue ArgumentError
  puts "option"
end
begin
  doc.to_xml { true }
  raise "ignored to_xml block"
rescue ArgumentError
  puts "option"
end
begin
  RattleXML.serialize("<a/>")
  raise "accepted non-document in serialize"
rescue TypeError
  puts "type"
end
begin
  RattleXML.parse_ns(nil)
  raise "accepted non-string in parse_ns"
rescue TypeError
  puts "type"
end
begin
  RattleXML.events(nil)
  raise "accepted non-string in events"
rescue TypeError
  puts "type"
end
begin
  doc.canonicalize(99)
  raise "accepted unsupported canonicalize mode"
rescue NotImplementedError
  puts "unsupported"
end
begin
  doc.canonicalize { true }
  raise "ignored canonicalize block"
rescue ArgumentError
  puts "option"
end
begin
  RattleXML.canonicalize("<a/>")
  raise "accepted non-document in canonicalize"
rescue TypeError
  puts "type"
end
begin
  doc.canonicalize(Nokogiri::XML::XML_C14N_1_0, ["a"])
  raise "accepted inclusive prefixes in inclusive C14N 1.0"
rescue NotImplementedError
  puts "unsupported"
end
begin
  doc.canonicalize(Nokogiri::XML::XML_C14N_EXCLUSIVE_1_0, "a")
  raise "accepted non-array inclusive prefixes"
rescue TypeError
  puts "type"
end
begin
  doc.canonicalize(Nokogiri::XML::XML_C14N_EXCLUSIVE_1_0, [1])
  raise "accepted non-string inclusive prefix element"
rescue TypeError
  puts "type"
end
begin
  RattleXML.canonicalize_exc("<a/>")
  raise "accepted non-document in canonicalize_exc"
rescue TypeError
  puts "type"
end
begin
  doc.root.canonicalize(99)
  raise "accepted unsupported element canonicalize mode"
rescue NotImplementedError
  puts "unsupported"
end
begin
  doc.root.canonicalize(Nokogiri::XML::XML_C14N_1_0, ["a"])
  raise "accepted inclusive prefixes on element C14N 1.0"
rescue NotImplementedError
  puts "unsupported"
end
begin
  doc.root.canonicalize { true }
  raise "ignored element canonicalize block"
rescue ArgumentError
  puts "option"
end
begin
  doc.root.canonicalize(Nokogiri::XML::XML_C14N_EXCLUSIVE_1_0, [1])
  raise "accepted non-string inclusive prefix on element canonicalize"
rescue TypeError
  puts "type"
end
