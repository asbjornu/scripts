# frozen_string_literal: true

require 'zlib'

RSpec.describe MediaCompressor::ImageTransparency do
  def opaque?(path)
    described_class.unused_alpha?(path, 'png')
  end

  around do |example|
    Dir.mktmpdir('mc-transparency') do |dir|
      @dir = dir
      example.run
    end
  end

  def chunk(type, data)
    [data.bytesize].pack('N') + type.b + data + [Zlib.crc32(type + data)].pack('N')
  end

  def paeth(left, above, upper_left)
    estimate = left + above - upper_left
    left_distance = (estimate - left).abs
    above_distance = (estimate - above).abs
    upper_left_distance = (estimate - upper_left).abs
    return left if left_distance <= above_distance && left_distance <= upper_left_distance
    return above if above_distance <= upper_left_distance

    upper_left
  end

  def filter_predictor(filter, left, above, upper_left)
    return 0 if filter.zero?
    return left if filter == 1
    return above if filter == 2
    return (left + above) >> 1 if filter == 3

    paeth(left, above, upper_left)
  end

  def filter_row(row, previous, bytes_per_pixel, filter)
    bytes = row.bytes
    previous_bytes = previous ? previous.bytes : Array.new(bytes.length, 0)
    bytes.each_with_index.map do |value, index|
      left = index >= bytes_per_pixel ? bytes[index - bytes_per_pixel] : 0
      above = previous_bytes[index]
      upper_left = index >= bytes_per_pixel ? previous_bytes[index - bytes_per_pixel] : 0
      (value - filter_predictor(filter, left, above, upper_left)) & 0xff
    end.pack('C*')
  end

  def png_options(name, size:, color_type:, bit_depth:, filter: 0)
    { name: name, width: size[0], height: size[1], color_type: color_type,
      bit_depth: bit_depth, filter: filter }
  end

  def write_png(options, &pixel)
    compressed = Zlib::Deflate.deflate(png_raw(options, &pixel))
    path = File.join(@dir, options[:name])
    File.binwrite(path, png_document(png_header(options), compressed))
    path
  end

  def png_raw(options)
    channels = options[:color_type] == 6 ? 4 : 2
    bytes_per_sample = options[:bit_depth] / 8
    bytes_per_pixel = channels * bytes_per_sample
    raw = +''.b
    previous = nil
    options[:height].times do |y|
      row = +''.b
      options[:width].times do |x|
        channels.times { |c| row << pack_sample(yield(x, y, c), bytes_per_sample) }
      end
      raw << [options[:filter]].pack('C') << filter_row(row, previous, bytes_per_pixel, options[:filter])
      previous = row
    end
    raw
  end

  def pack_sample(value, bytes_per_sample)
    bytes_per_sample == 2 ? [value].pack('n') : [value].pack('C')
  end

  def png_header(options)
    [options[:width], options[:height], options[:bit_depth],
     options[:color_type], 0, 0, 0].pack('NNCCCCC')
  end

  def png_document(header, compressed)
    middle = [compressed.bytesize / 2, 1].min
    MediaCompressor::PngFile::SIGNATURE + chunk('IHDR', header) +
      chunk('IDAT', compressed.byteslice(0, middle)) +
      chunk('IDAT', compressed.byteslice(middle, compressed.bytesize - middle)) +
      chunk('IEND', ''.b)
  end

  it 'detects fully opaque RGBA and 16-bit grayscale alpha PNGs' do
    5.times do |filter|
      options = png_options("opaque-#{filter}.png", size: [5, 4], color_type: 6,
                                                    bit_depth: 8, filter: filter)
      path = write_png(options) do |x, y, channel|
        channel == 3 ? 255 : ((x * 53) + (y * 97) + channel)
      end

      expect(opaque?(path)).to be(true)
    end
    gray = png_options('opaque-gray.png', size: [3, 3], color_type: 4, bit_depth: 16)
    gray_path = write_png(gray) do |_x, _y, channel|
      channel.zero? ? 0x1234 : 0xffff
    end

    expect(opaque?(gray_path)).to be(true)
  end

  it 'rejects PNGs with any transparent pixel' do
    options = png_options('transparent.png', size: [3, 3], color_type: 6, bit_depth: 8)
    path = write_png(options) do |x, y, channel|
      channel == 3 && x == 2 && y == 1 ? 128 : 255
    end

    expect(opaque?(path)).to be(false)
  end

  it 'rejects non-PNG files and formats' do
    path = File.join(@dir, 'not.png')
    File.binwrite(path, 'not a png')

    expect(opaque?(path)).to be(false)
    expect(described_class.unused_alpha?(path, 'jpeg')).to be(false)
  end
end
