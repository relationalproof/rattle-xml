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
    end
  end
end
