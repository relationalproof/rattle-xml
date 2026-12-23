require "rattle_xml"

def invalid(xml)
  Nokogiri.XML(xml)
  raise "accepted invalid or unsupported document"
rescue Nokogiri::XML::SyntaxError
  puts "invalid"
end

def unsupported
  yield
  raise "unsupported entry point succeeded"
rescue NotImplementedError
  puts "unsupported"
end

invalid("<?xml version='1.0' encoding='UTF-16'?><a/>")
invalid("<!--c--><?xml version='1.0'?><a/>")
invalid("<r><?XmL?></r>")
invalid("<r/><?pi")
invalid("")
invalid("<a>")
invalid("<a></b>")
invalid("<a/><b/>")
invalid("<a x='a' x='b'/>")
invalid("<a>&custom;</a>")
invalid("<!DOCTYPE a><a/>")
invalid("<a/>tail")
invalid("<a>\x00</a>")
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
