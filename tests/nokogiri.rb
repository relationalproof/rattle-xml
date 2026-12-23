# Run after ./check.sh with a Ruby installation that includes Nokogiri.
require "nokogiri"
require "open3"

binary = File.expand_path("../bazel-bin/cli/escape_text", __dir__)
def round_trip(binary, name, raw)
  escaped, status = Open3.capture2(binary, stdin_data: raw)
  raise "#{name}: process failed with #{status}" unless status.success?
  doc = Nokogiri::XML("<root>#{escaped}</root>") { |cfg| cfg.strict.nonet }
  raise "#{name}: unexpected markup" unless doc.root.children.all?(&:text?)
  raise "#{name}: text changed" unless doc.root.text == raw
end

samples = {
  empty: "",
  markup: "<tag> & \"quotes\" 'quotes' ]]>",
  entity: "&amp; &#13; &lt;",
  whitespace: "\r\n\t\r",
  unicode: "中文 & café <🌱>",
  across_reads: ("a" * 8191) + "🌱]]>" + ("&" * 9000),
}
samples.each { |name, raw| round_trip(binary, name, raw) }
puts "Nokogiri #{Nokogiri::VERSION} round trips passed (#{samples.size})"

# XML 1.0 Fifth Edition, production [2]. Split into batches below libxml2's
# text-node limit, including the non-BMP range and excluding surrogates.
count = 0
[[9, 10, 13], 0x20..0xD7FF, 0xE000..0xFFFD, 0x10000..0x10FFFF].each do |range|
  range.each_slice(65536) do |points|
    round_trip(binary, "batch starting at #{points.first}", points.pack("U*"))
    count += points.length
  end
end
puts "All #{count} XML 1.0 character values round-tripped"
