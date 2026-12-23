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
      }
    RT
  end
end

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
