require "RRD"
require "yaml"
require "base64"
require 'fcntl'
require "./src/collectd"
require "./src/config/config"
require "./src/logging"
require "./src/util"

# don't error when the file is locked
# no clue what will actually happen
ENV["RRD_LOCKING"] ||= "none"

class Colors
  Crimson = "#DC143C"
  Coral = "#FF7F50"
  LightSeaGreen = "#20B2AA"
  MediumOrchid = "#BA55D3"
  CornFlowerBlue = "#6495ED"
  DarkSeaGreen = "#8FBC8F"
  OliveDrab = "#6B8E23"
  LightPink = "#FFB6C1"

  DEFAULTS = [
    Colors::Crimson,  Colors::LightSeaGreen,
    Colors::MediumOrchid, Colors::CornFlowerBlue, Colors::DarkSeaGreen,
    Colors::LightPink, Colors::Coral
  ].freeze

  def initialize
    @queue = DEFAULTS.dup
  end

  def next_color
    @queue = DEFAULTS.dup if @queue.empty?
    @queue.shift
  end
end

class Graph
  include Logging

  DEFAULT_GRAPH_WIDTH = 600
  DEFAULT_GRAPH_HEIGHT = 250
  DEFAULT_AGGREGATION = "avg"
  DEFAULT_SPAN = "6hour"

  # rrdtool stores these types as a rate per second
  def rate? = @files.first.info.values.intersect?(%w[DERIVE COUNTER])

  private def graph_args options={}
    span = options[:span] || DEFAULT_SPAN
    span = "1#{span}" if not span[0].numeric?

    [
      "--start=end-#{span}",
      "--end=now",
      "--title=#{title}",
      "--width=#{options[:width] || DEFAULT_GRAPH_WIDTH}",
      "--height=#{options[:height] || DEFAULT_GRAPH_HEIGHT}",
      "--font=DEFAULT:#{options[:font] || "0"}",
      "--full-size-mode",
      *(yaml[:unit]&.then {"--vertical-label=#{rate? ? "#{it}/s" : it}"}),
      *(options[:dark]&.then {[
        "--color=BACK#000000",
        "--color=CANVAS#222222",
        "--color=SHADEA#dc143c",
        "--color=SHADEB#dc143c",
        "--color=FONT#dc143c",
      ]}),
    ]
  end

  # may return nil
  def render options={}
    r, w = IO.pipe autoclose: true, binmode: true
    r.singleton_class.undef_method(:to_path) # unnecessary in puma master
    max_pipe_size = File.read("/proc/sys/fs/pipe-max-size").to_i
    r.fcntl(Fcntl::F_SETPIPE_SZ, max_pipe_size)

    logger.debug yaml
    logger.debug options

    args = ["/dev/fd/#{w.fileno}", *graph_args(options)]

    colors = Colors.new

    max_legend_length = lines.map { it.legend.length }.max

    # rrdtool stacks upwards, so draw in reverse to have the first line on top
    args << "--legend-direction=bottomup" if yaml[:stacked]
    (yaml[:stacked] ? lines.reverse : lines).each_with_index do |line, lineno|
      file = line.file.path
      ds = line.ds
      legend = line.legend.ljust(max_legend_length)
      color = line.color || colors.next_color
      cf = options[:cf] || DEFAULT_AGGREGATION
      statement = yaml[:area] ? "AREA" : "LINE"
      stack = ":STACK" if yaml[:stacked]
      skipscale = ":skipscale" if line.skipscale
      format = "%6.2lf"

      vname_in = "#{ds}#{lineno}"
      vname_out = if line.inverted then "inv_#{vname_in}_#{cf}" else "#{vname_in}_#{cf}" end

      args << "DEF:#{vname_in}_min=#{file}:#{ds}:MIN"
      args << "DEF:#{vname_in}_avg=#{file}:#{ds}:AVERAGE"
      args << "DEF:#{vname_in}_max=#{file}:#{ds}:MAX"
      args << "CDEF:inv_#{vname_in}_#{cf}=#{vname_in}_#{cf},-1,*" if line.inverted
      args << "VDEF:vdef_#{vname_in}_min=#{vname_in}_min,MINIMUM"
      args << "VDEF:vdef_#{vname_in}_avg=#{vname_in}_avg,AVERAGE"
      args << "VDEF:vdef_#{vname_in}_max=#{vname_in}_max,MAXIMUM"
      args << "VDEF:vdef_#{vname_in}_lst=#{vname_in}_avg,LAST"
      args << "COMMENT:\\j" if not options[:nocomment]
      args << "#{statement}:#{vname_out}#{color}:#{legend}#{stack}#{skipscale}"
      if not options[:nocomment]
        args << "GPRINT:vdef_#{vname_in}_lst:#{format}%s last\\t"
        args << "GPRINT:vdef_#{vname_in}_min:#{format}%s min\\t"
        args << "GPRINT:vdef_#{vname_in}_avg:#{format}%s avg\\t"
        args << "GPRINT:vdef_#{vname_in}_max:#{format}%s max"
      end
    end
    args += yaml[:opts] if yaml[:opts]

    logger.debug args
    start = Time.now
    begin
      logger.debug RRD.graphv(*args)
    rescue Exception => ex
      w.close
      r.close
      raise ex
    else
      w.close
      logger.debug "RRD ran for #{(Time.now - start) * 1000}ms"
      return r
    end
  end
end

class Host
  def load
    if self["load"]&.[]("load")
      instance = self["load"]["load"]
      info = instance.files.first.info
      return if info["last_update"]& - Time.now.to_i > 5 * 60
      [info["ds[shortterm].last_ds"]&.to_f, info["ds[midterm].last_ds"]&.to_f, info["ds[longterm].last_ds"]&.to_f]
    end
  end
end

class RRDFile
  include Logging

  def info = RRD.info(path)

  def get_dss
    info.keys.map { /^ds\[(\w+)\]/.match(it)&.[] 1 }.select(&:itself).uniq
  end

end
