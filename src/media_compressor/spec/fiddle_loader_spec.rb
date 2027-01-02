# frozen_string_literal: true

RSpec.describe MediaCompressor::FiddleLoader do
  it 'loads Fiddle' do
    expect { described_class.require_fiddle }.not_to raise_error
    expect(defined?(Fiddle)).to eq('constant')
  end
end
