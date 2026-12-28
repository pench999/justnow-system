require 'haml'
require 'ostruct'

# Load the real rack plugins without connecting to or writing a database.
module Yabitz
  module Plugin; end
  module Model
    class Host
      def self.status_title(status)
        status
      end
    end
  end
end
require_relative '../../lib/yabitz/misc/racktype'
require_relative '../../lib/yabitz/plugin/rack_standard'
require_relative '../../lib/yabitz/plugin/rack_fairway'

RACK_TYPES = [Yabitz::Plugin::StandardRack42U, Yabitz::Plugin::StandardRack36U,
              Yabitz::Plugin::StandardRack47UAlphabetic, Yabitz::Plugin::FukuokaRack47U].freeze
module Yabitz::Plugin
  def self.get(type)
    raise "Unexpected plugin lookup: #{type}" unless type == :racktype
    RACK_TYPES.sort_by {|plugin| -plugin.plugin_priority}
  end
end
SLOTS = {'' => [1, 2, 3, 4], 'f' => [1, 2], 'r' => [3, 4],
         'f1' => [1], 'f2' => [2], 'r1' => [3], 'r2' => [4]}.freeze

def check(condition, message)
  raise message unless condition
end

def host_fixture(id, height, child=false)
  OpenStruct.new(:oid => id, :display_name => "#{child ? 'CHILD' : 'HOST'}-#{id}",
    :hwinfo => OpenStruct.new(:unit_height => height, :name => 'Fixture'),
    :parent => nil, :hwid => '', :service => nil, :localips => [], :globalips => [],
    :virtualips => [], :notes => '', :os => '', :cpu => '', :memory => '', :disk => '',
    :children => [], :status => 'IN_SERVICE', :type => 'real')
end

def parsed_rows(html)
  active = {}
  result = {}
  html.scan(/<tr\b[^>]*>(.*?)<\/tr>/m).each_with_index do |capture, index|
    cells = capture.first.scan(/<td\b([^>]*)>(.*?)<\/td>/m)
    row = active.transform_values {|_, owner| owner}
    cursor = 0
    cells.each do |attrs, body|
      cursor += 1 while row.key?(cursor)
      span = [attrs[/\bcolspan=['"](\d+)/, 1].to_i, 1].max
      height = [attrs[/\browspan=['"](\d+)/, 1].to_i, 1].max
      owner = body[/\bHOST-(\d+)<\/a>/, 1]&.to_i
      span.times do |offset|
        column = cursor + offset
        check(!row.key?(column), "Overlapping cells at row #{index}, column #{column}")
        row[column] = owner
        active[column] = [height, owner] if height > 1
      end
      cursor += span
    end
    check(row.keys.sort == [0, 1, 2, 3, 4], "Invalid table width at row #{index}: #{row.keys.sort}")
    label = cells.first.last.gsub(/<[^>]*>/, '').strip
    result[label] = row if index > 0
    active = active.transform_values {|remaining, owner| [remaining - 1, owner]}.reject {|_, (remaining, _)| remaining <= 0}
  end
  check(active.empty?, 'Rowspan extends beyond rack boundary')
  result
end

def render_case(type, placements, with_child=false, mobile=false)
  label = type.rack_label_example
  context = Object.new
  context.instance_variable_set(:@rack, OpenStruct.new(:label => label))
  context.instance_variable_set(:@highlight_host_oids, [])
  context.instance_variable_set(:@mobile_view, mobile)
  units = {}
  expected = {}
  placements.each_with_index do |(start, suffix, height), i|
    host = host_fixture(i + 1, height)
    host.children = [host_fixture(100 + i, 1, true)] if with_child
    location = format('%s-%02d%s', label, start, suffix)
    ([location] + type.upper_rackunit_labels(location, height - 1)).each do |position|
      check(!units.key?(position), 'Overlapping test fixture')
      units[position] = host
    end
    (start...(start + height)).each do |unit|
      SLOTS.fetch(suffix).each do |column|
        key = [format('%s-%02d', label, unit), column]
        check(!expected.key?(key), 'Overlapping fixture cells')
        expected[key] = host.oid
      end
    end
  end
  context.instance_variable_set(:@units, units)
  html = Haml::Engine.new(type.rack_display_template).render(context)
  rows = parsed_rows(html)
  check(rows.size == type.rackunit_space_list(label).size, 'Missing or duplicated rack unit rows')
  rows.each do |label_key, columns|
    (1..4).each {|column| check(columns[column] == expected[[label_key, column]], "Wrong occupancy at #{label_key}, column #{column}")}
  end
  placements.each_with_index do |(_, _, height), i|
    check(html.scan(/>HOST-#{i + 1}<\/a>/).size == 1, "Host #{i + 1} rendered more than once")
    cell = html.scan(/<td\b([^>]*)>(.*?)<\/td>/m).find {|_, body| body.include?(">HOST-#{i + 1}</a>")}
    check(cell && cell.first[/\browspan=['"](\d+)/, 1].to_i == height, 'Wrong host rowspan')
    if with_child
      check(html.scan(/>CHILD-#{100 + i}<\/a>/).size == 1, 'Child missing or duplicated')
    end
    expected_link = mobile ? "/mobile/#host/#{i + 1}" : "/ybz/host/#{i + 1}"
    check(html.include?("href='#{expected_link}'") || html.include?("href=\"#{expected_link}\""), 'Wrong host link')
  end
  html
end

count = 0
RACK_TYPES.each do |type|
  render_case(type, [])
  count += 1
  SLOTS.each_key do |suffix|
    [1, 2, 3, 4, 6].each do |height|
      render_case(type, [[10, suffix, height]])
      count += 1
    end
  end
  mixed = [[[10, 'f1', 2], [10, 'f2', 3], [10, 'r1', 4], [10, 'r2', 6]],
           [[10, 'f1', 2], [8, 'f1', 2], [5, 'f1', 3], [9, 'f2', 4], [10, 'r1', 3], [7, 'r2', 5]],
           [[10, 'f', 4], [11, 'r1', 2], [9, 'r1', 2], [9, 'r2', 3]],
           [[10, 'r', 4], [11, 'f1', 2], [9, 'f1', 2], [9, 'f2', 3]],
           [[20, '', 2], [10, 'f1', 4], [5, '', 3]],
           [[1, 'f1', 4], [1, 'f2', 2], [1, 'r1', 3], [1, 'r2', 6]]]
  mixed.each do |placements|
    [false, true].each do |mobile|
      render_case(type, placements, true, mobile)
      count += 1
    end
  end
  top = type.rackunit_space_list(type.rack_label_example).size
  render_case(type, [[top - 3, 'f1', 4], [top - 1, 'r2', 2]])
  count += 1
end
puts "PASS: #{count} rack renders; 1/2/3/4/6U, four rack types, full/half/quarter, mixed heights, adjacent hosts, boundaries, children and mobile links."

if ARGV[0]
  html = render_case(Yabitz::Plugin::StandardRack42U,
    [[10, 'f1', 2], [10, 'f2', 3], [10, 'r1', 4], [10, 'r2', 6]], true)
  File.write(ARGV[0], "<!doctype html><meta charset='utf-8'><title>Multi-U rack regression</title>#{html}")
end
