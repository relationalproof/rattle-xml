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
    [kind, node.name]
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

Dir.mktmpdir("reader_", ROOT) do |dir|
  Dir.mkdir(File.join(dir, "src"))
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
puts "PASS Nokogiri #{Nokogiri::VERSION} reader matched #{count} events in #{tests.length} documents"
