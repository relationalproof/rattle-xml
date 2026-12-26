# Explicit opt-in for the VM linked by build-rattleruby.py. The default
# Nokogiri load shim keeps rejecting HTML and document parsing.
raise LoadError, "RattleXML requires RattleRuby" unless RUBY_ENGINE == "rattleruby"
require "nokogiri"

module RattleXML
  BUILD = Object.new.freeze

  def self.parse(*args)
    raise ArgumentError, "expected exactly one XML string" unless args.length == 1
    input = args[0]
    raise TypeError, "expected XML string" unless input.is_a?(String)
    raise ArgumentError, "parser options are not supported" if block_given?
    rows = __rattle_xml_parse__(input)
    if rows.is_a?(Integer)
      raise Nokogiri::XML::SyntaxError, "invalid or unsupported XML at byte #{rows}"
    end

    nodes = []
    arena = [rows, nodes].freeze
    document = Nokogiri::XML::Document.new(BUILD, nil, "document", 9, nil, [], arena)
    rows.each do |row|
      parent = row[1].nil? ? document : nodes[row[1]]
      value = row[2]
      case row[0]
      when :element
        node = Nokogiri::XML::Element.new(BUILD, parent, value, 1, nil, row[3], arena)
      when :text
        node = Nokogiri::XML::Text.new(BUILD, parent, "text", 3, value, [], arena)
      when :cdata
        node = Nokogiri::XML::CDATA.new(BUILD, parent, "#cdata-section", 4, value, [], arena)
      when :pi
        node = Nokogiri::XML::ProcessingInstruction.new(BUILD, parent, row[4], 7, value, [], arena)
      when :comment
        node = Nokogiri::XML::Comment.new(BUILD, parent, "comment", 8, value, [], arena)
      else
        raise "unexpected RattleXML node kind"
      end
      parent.children << node
      nodes << node
      row[3].each { |pair| pair.freeze }
      row[3].freeze
      row.freeze
    end
    nodes.each { |n| n.children.freeze }
    rows.freeze
    nodes.freeze
    document.children.freeze
    document
  end

  def self.serialize(*args)
    raise ArgumentError, "expected one XML document" unless args.length == 1 && !block_given?
    doc = args[0]
    raise TypeError, "expected Nokogiri::XML::Document" unless doc.is_a?(Nokogiri::XML::Document)
    doc.to_xml
  end

  def self.canonicalize(*args)
    raise ArgumentError, "expected XML document and optional with_comments flag" unless (args.length == 1 || args.length == 2) && !block_given?
    doc = args[0]
    raise TypeError, "expected Nokogiri::XML::Document" unless doc.is_a?(Nokogiri::XML::Document)
    with_comments = args.length == 2 ? args[1] : false
    raise TypeError, "expected boolean with_comments flag" unless with_comments == true || with_comments == false
    doc.canonicalize(Nokogiri::XML::XML_C14N_1_0, nil, with_comments)
  end

  def self.canonicalize_exc(*args)
    raise ArgumentError, "expected XML document, optional inclusive prefixes, and optional with_comments flag" unless (args.length >= 1 && args.length <= 3) && !block_given?
    doc = args[0]
    raise TypeError, "expected Nokogiri::XML::Document" unless doc.is_a?(Nokogiri::XML::Document)
    inclusive = args.length >= 2 ? args[1] : nil
    with_comments = args.length == 3 ? args[2] : false
    raise TypeError, "expected boolean with_comments flag" unless with_comments == true || with_comments == false
    doc.canonicalize(Nokogiri::XML::XML_C14N_EXCLUSIVE_1_0, inclusive, with_comments)
  end

  def self.canonicalize_arena(rows, root_idx, args, has_block)
    raise ArgumentError, "canonicalize block is not supported" if has_block
    raise ArgumentError, "wrong number of arguments" if args.length > 3
    mode = args.length >= 1 ? args[0] : Nokogiri::XML::XML_C14N_1_0
    inclusive = args.length >= 2 ? args[1] : nil
    with_comments = args.length >= 3 ? args[2] : false
    raise TypeError, "expected boolean with_comments flag" unless with_comments == true || with_comments == false
    if mode == Nokogiri::XML::XML_C14N_1_0
      raise NotImplementedError, "inclusive namespaces are only supported in XML_C14N_EXCLUSIVE_1_0" unless inclusive.nil?
      encoded = root_idx.nil? ? __rattle_xml_canonicalize__(rows, with_comments) : __rattle_xml_canonicalize_node__(rows, root_idx, with_comments)
    elsif mode == Nokogiri::XML::XML_C14N_EXCLUSIVE_1_0
      prefixes = if inclusive.nil?
                   []
                 else
                   raise TypeError, "expected Array of inclusive namespace prefixes" unless inclusive.is_a?(Array)
                   inclusive.each do |p|
                     raise TypeError, "expected String inclusive namespace prefix" unless p.is_a?(String)
                   end
                   inclusive
                 end
      encoded = if root_idx.nil?
                  __rattle_xml_canonicalize_exc__(rows, prefixes, with_comments)
                else
                  __rattle_xml_canonicalize_exc_node__(rows, root_idx, prefixes, with_comments)
                end
    else
      raise NotImplementedError, "only XML_C14N_1_0 and XML_C14N_EXCLUSIVE_1_0 are supported"
    end
    raise NamespaceError, "cannot canonicalize invalid XML or namespace document" if encoded.nil?
    encoded
  end

  def self.events(*args)
    raise ArgumentError, "expected exactly one XML string" unless args.length == 1
    input = args[0]
    raise TypeError, "expected XML string" unless input.is_a?(String)
    raise ArgumentError, "parser options are not supported" if block_given?
    evs = __rattle_xml_events__(input)
    if evs.is_a?(Integer)
      raise Nokogiri::XML::SyntaxError, "invalid or unsupported XML at byte #{evs}"
    end
    evs.each do |ev|
      ev[1].freeze
      if ev[0] == :start_element || ev[0] == :empty_element
        ev[2].each do |pair|
          pair[0].freeze
          pair[1].freeze
          pair.freeze
        end
        ev[2].freeze
      elsif ev[0] == :pi
        ev[2].freeze
      end
      ev.freeze
    end
    evs.freeze
  end

  def self.parse_ns(*args)
    raise ArgumentError, "expected exactly one XML string" unless args.length == 1
    input = args[0]
    raise TypeError, "expected XML string" unless input.is_a?(String)
    raise ArgumentError, "parser options are not supported" if block_given?
    rows = __rattle_xml_parse_ns__(input)
    if rows.is_a?(Integer)
      raise Nokogiri::XML::SyntaxError, "invalid or unsupported XML at byte #{rows}"
    end
    if rows.nil?
      raise NamespaceError, "invalid XML Namespaces 1.0 document"
    end

    nodes = []
    arena = [rows, nodes].freeze
    document = NsDocument.new(BUILD, nil, :document, nil, "document", nil, [], arena)
    rows.each do |row|
      parent = row[1].nil? ? document : nodes[row[1]]
      kind = row[0]
      ns_uri = row[2]
      payload = row[3]
      fields = row[4]
      target = row[5]
      node = case kind
             when :element
               NsNode.new(BUILD, parent, :element, ns_uri, payload, nil, fields, arena)
             when :text
               NsNode.new(BUILD, parent, :text, nil, "text", payload, [], arena)
             when :cdata
               NsNode.new(BUILD, parent, :cdata, nil, "#cdata-section", payload, [], arena)
             when :pi
               NsNode.new(BUILD, parent, :pi, nil, target, payload, [], arena)
             when :comment
               NsNode.new(BUILD, parent, :comment, nil, "comment", payload, [], arena)
             else
               raise "unexpected RattleXML node kind"
             end
      parent.children << node
      nodes << node
      fields.each do |triple|
        triple[0].freeze if triple[0]
        triple[1].freeze
        triple[2].freeze
        triple.freeze
      end
      fields.freeze
      row.freeze
    end
    nodes.each { |n| n.children.freeze }
    rows.freeze
    nodes.freeze
    document.children.freeze
    document
  end
end

module Nokogiri
  class SyntaxError < StandardError
  end

  module CSS
    class SyntaxError < Nokogiri::SyntaxError
    end
  end

  def self.XML(*args, &block)
    RattleXML.parse(*args, &block)
  end

  module XML
    XML_C14N_1_0 = 0
    XML_C14N_EXCLUSIVE_1_0 = 1

    class SyntaxError < Nokogiri::SyntaxError
    end

    def self.parse(*args, &block)
      RattleXML.parse(*args, &block)
    end

    module XPath
      class SyntaxError < Nokogiri::XML::SyntaxError
      end
    end

    class NodeSet
      include Enumerable
      attr_reader :document

      def initialize(document, nodes)
        @document = document
        @nodes = nodes.freeze
        freeze
      end

      def each(&block)
        return @nodes.each unless block
        @nodes.each(&block)
        self
      end

      def [](i)
        @nodes[i]
      end

      def first
        @nodes.first
      end

      def last
        @nodes.last
      end

      def length
        @nodes.length
      end
      alias_method :size, :length

      def empty?
        @nodes.empty?
      end

      def text
        @nodes.map { |node| node.text }.join
      end
      alias_method :inner_text, :text
    end

    class Node
      attr_reader :name, :type, :children, :parent, :document

      def initialize(*args)
        # Legacy constructors and HTML/Loofah subclasses must still fail closed.
        Nokogiri.parse(*args) unless args.length == 7 && args[0].equal?(RattleXML::BUILD)
        @parent = args[1]
        @arena = args[6]
        @index = @parent ? @arena[1].length : nil
        @document = @parent ? @parent.document : self
        @name = args[2].freeze
        @type = args[3]
        @value = args[4]
        @value.freeze if @value
        @fields = {}
        args[5].each { |pair| @fields[pair[0].freeze] = pair[1].freeze }
        @fields.freeze
        @children = []
        freeze
      end

      def element?
        @type == 1
      end

      def text?
        @type == 3
      end

      def cdata?
        @type == 4
      end

      def comment?
        @type == 8
      end

      def processing_instruction?
        @type == 7
      end

      def document?
        @type == 9
      end

      def [](key)
        @fields[key]
      end

      def keys
        @fields.keys
      end

      def element_children
        @children.select { |child| child.element? }
      end

      def css(*args, &block)
        query(args, true, false, &block)
      end

      def at_css(*args, &block)
        query(args, true, true, &block)
      end

      def xpath(*args, &block)
        query(args, false, false, &block)
      end

      def at_xpath(*args, &block)
        query(args, false, true, &block)
      end

      # Iterative traversal avoids recursion for deeply nested XML.
      def content
        return @value if @value
        result = +""
        pending = @children.reverse
        until pending.empty?
          node = pending.pop
          if node.element?
            node.children.reverse_each { |child| pending << child }
          elsif node.text? || node.cdata?
            result << node.content
          end
        end
        result
      end
      alias_method :text, :content

      private

      def query(args, css, first)
        raise ArgumentError, "expected one selector" unless args.length == 1 && !block_given?
        raise TypeError, "expected selector string" unless args[0].is_a?(String)
        indices = __rattle_xml_query__(@arena[0], @index, args[0], css)
        unless indices
          raise Nokogiri::CSS::SyntaxError, "invalid or unsupported CSS selector" if css
          raise Nokogiri::XML::XPath::SyntaxError, "invalid or unsupported XPath"
        end
        nodes = @arena[1]
        return indices.empty? ? nil : nodes[indices.first] if first
        NodeSet.new(@document, indices.map { |i| nodes[i] })
      end
    end

    class Element < Node
      def canonicalize(*args)
        RattleXML.canonicalize_arena(@arena[0], @index, args, block_given?)
      end
    end

    class Text < Node
    end

    class CDATA < Text
    end

    class ProcessingInstruction < Node
    end

    class Comment < Node
    end

    class Document
      def self.parse(*args, &block)
        Nokogiri.parse(*args) unless self == Nokogiri::XML::Document
        RattleXML.parse(*args, &block)
      end

      def root
        @children.find { |child| child.element? }
      end

      def to_xml(*args)
        raise ArgumentError, "serialization options are not supported" unless args.empty? && !block_given?
        encoded = __rattle_xml_serialize__(@arena[0])
        raise Nokogiri::XML::SyntaxError, "cannot serialize malformed XML arena" if encoded.nil?
        encoded
      end

      def canonicalize(*args)
        RattleXML.canonicalize_arena(@arena[0], nil, args, block_given?)
      end
    end
  end
end

module RattleXML
  class NamespaceError < Nokogiri::XML::SyntaxError
  end

  class NsNode
    attr_reader :kind, :namespace_uri, :local_name, :children, :parent, :document, :attributes

    def initialize(*args)
      raise ArgumentError, "use RattleXML.parse_ns" unless args.length == 8 && args[0].equal?(RattleXML::BUILD)
      @parent = args[1]
      @arena = args[7]
      @index = @parent ? @arena[1].length : nil
      @document = @parent ? @parent.document : self
      @kind = args[2]
      @namespace_uri = args[3]
      @namespace_uri.freeze if @namespace_uri
      @local_name = args[4].freeze
      @value = args[5]
      @value.freeze if @value
      @attributes = args[6].map { |triple| [triple[0] ? triple[0].freeze : nil, triple[1].freeze, triple[2].freeze].freeze }.freeze
      @children = []
      freeze
    end

    def name
      @local_name
    end

    def element?
      @kind == :element
    end

    def text?
      @kind == :text
    end

    def cdata?
      @kind == :cdata
    end

    def comment?
      @kind == :comment
    end

    def processing_instruction?
      @kind == :pi
    end

    def document?
      @kind == :document
    end

    def attr(ns_uri, local)
      found = @attributes.find { |triple| triple[0] == ns_uri && triple[1] == local }
      found ? found[2] : nil
    end

    def element_children
      @children.select { |child| child.element? }
    end

    def content
      return @value if @value
      result = +""
      pending = @children.reverse
      until pending.empty?
        node = pending.pop
        if node.element?
          node.children.reverse_each { |child| pending << child }
        elsif node.text? || node.cdata?
          result << node.content
        end
      end
      result
    end
    alias_method :text, :content

    def select_ns(*args)
      raise ArgumentError, "expected step array" unless args.length == 1 && !block_given?
      steps = args[0]
      raise TypeError, "expected Array of steps" unless steps.is_a?(Array)
      indices = __rattle_xml_query_ns__(@arena[0], @index, steps)
      nodes = @arena[1]
      indices.map { |i| nodes[i] }.freeze
    end

    def xpath(*args)
      run_xpath_ns(args, false, block_given?)
    end

    def at_xpath(*args)
      run_xpath_ns(args, true, block_given?)
    end

    private

    def run_xpath_ns(args, first, has_block)
      raise ArgumentError, "expected XPath and optional namespace bindings" unless (args.length == 1 || args.length == 2) && !has_block
      expr = args[0]
      raise TypeError, "expected XPath string" unless expr.is_a?(String)
      pairs = []
      if args.length == 2
        map = args[1]
        raise TypeError, "expected Hash of prefix => uri bindings" unless map.is_a?(Hash)
        map.each do |k, v|
          raise TypeError, "expected string prefix and URI" unless k.is_a?(String) && v.is_a?(String)
          pairs << [k, v]
        end
      end
      indices = __rattle_xml_xpath_ns__(@arena[0], @index, expr, pairs)
      raise Nokogiri::XML::XPath::SyntaxError, "invalid or unbound namespaced XPath" if indices.nil?
      nodes = @arena[1]
      return indices.empty? ? nil : nodes[indices.first] if first
      indices.map { |i| nodes[i] }.freeze
    end
  end

  class NsDocument < NsNode
    def root
      @children.find { |child| child.element? }
    end
  end
end
