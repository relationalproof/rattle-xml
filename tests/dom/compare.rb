# Run unchanged with Nokogiri on CRuby and the opt-in RattleRuby adapter.
require "nokogiri"

def show_tree(doc)
  puts doc.root.name
  queue = [doc]
  until queue.empty?
    node = queue.shift
    raise "wrong document" unless node.document.equal?(doc)
    puts node.class.name
    puts node.name
    puts node.type
    puts node.document?
    puts node.element?
    puts node.text?
    puts node.cdata?
    puts node.comment?
    puts node.processing_instruction?
    puts node.content
    raise "text alias" unless node.text == node.content
    puts node.children.length
    if node.element?
      puts node.element_children.length
      puts node.keys.length
      node.keys.each do |key|
        puts key
        puts node[key]
      end
      raise "missing attribute" unless node["absent"].nil?
    end
    node.children.each do |child|
      raise "wrong parent" unless child.parent.equal?(node)
      queue << child
    end
  end
end

show_tree(Nokogiri.XML("<!--before--><茶 id='1' 產地='台灣 &amp; 日本'>水<b/>冰<c>子</c><!--註--></茶><!--after-->"))
show_tree(Nokogiri::XML.parse("<r><a x='&#x1F331;'/><b>one<![CDATA[<&amp;]]>two</b><a/></r>"))
show_tree(Nokogiri::XML::Document.parse("<r><x><x><x a='&#9;'/></x></x><x>\r\n&amp;&#13;</x></r>"))
show_tree(Nokogiri.XML("<root/>"))

show_tree(Nokogiri.XML("\uFEFF<?xml version='1.0' encoding='UTF-8' standalone='yes'?>" +
  "<?xml-stylesheet href='x'?>\n<r>one<?茶 \r\n x&amp;\r\ny  ?>two<?empty?></r><?after?>"))

# Exercise stack-based text traversal up to the normal libxml2 depth boundary.
deep = Nokogiri.XML("<n>" * 256 + "茶" + "</n>" * 256)
raise "deep traversal" unless deep.text == "茶"
puts deep.text
