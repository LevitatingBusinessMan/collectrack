require "./src/collectd"
require "./src/rrd"

# represents a graph
class Graph
  attr_reader :host, :plugin, :instance, :type, :type_instance, :files

  # type_instance is nil if the type instances are grouped
  def initialize instance, type, files, type_instance = nil
    @host = instance.host
    @plugin = instance.plugin
    @instance = instance
    @type = type
    @type_instance = type_instance
    @files = files
  end

  def yaml = @plugin.yaml(@type)

  def title
    title = yaml[:title] || @type
    if @type_instance
      title += " (#{@instance}/#{@type_instance})"
    elsif @instance.name
      title += " (#{@instance})"
    end
    "#{title} on #{@host}"
  end

  def lines
    order = yaml[:order] || []
    @files.flat_map { |file| 
      file.get_dss.map { |ds|
         line file, ds
      }
    }.reject(&:hidden)
    .sort_by { |l| [order.index {l.names.include? it} || order.length, l.legend] }
  end

  private def line file, ds
    Line.new self, file, ds
  end
end

class Line
  attr_reader :graph, :file, :ds

  def initialize graph, file, ds
    @graph = graph
    @file = file
    @ds = ds
  end

  def names
    instance = @file.type_instance
    [
      *(instance&.then {"#{instance}-#{ds}"}),
      ds,
      *instance
    ]
  end

  def color = @graph.yaml[:colors]&.find { |name, _color| names.include? name.to_s }&.second

  def legend = ds == "value" ? @file.type_instance || @file.type : names.first

  def inverted = @graph.yaml[:inverted]&.intersect?(names)

  def skipscale = @graph.yaml[:skipscale]&.intersect?(names)

  def hidden = @graph.yaml[:hidden]&.intersect?(names)
end

class PluginInstance
  def graphs
    @graphs ||= files.group_by(&:type).sort.flat_map do |type, files|
      if grouped? type, files
        [Graph.new(self, type, files)]
      else
        files.map { Graph.new self, type, [it], it.type_instance }
      end
    end
  end

  private def grouped? type, files
    @plugin.yaml(type).fetch(:grouped) { files.first.get_dss.length == 1 }
  end
end
