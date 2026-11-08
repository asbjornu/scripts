# frozen_string_literal: true

RSpec.describe MediaCompressor::SignalHandlers do
  it 'routes TERM and HUP through interrupt cancellation' do
    handlers = {}
    allow(Signal).to receive(:trap) do |name, handler = nil, &block|
      handlers[name] = handler || block
      'DEFAULT'
    end

    expect do
      described_class.with_handlers do
        handlers['TERM'].call
      end
    end.to raise_error(Interrupt)
    expect(described_class.exit_code).to eq(143)
    expect(handlers.keys).to include('TERM', 'HUP')
  end

  it 'preserves inherited ignored signal dispositions' do
    state = { 'TERM' => 'DEFAULT', 'HUP' => 'IGNORE' }
    allow(Signal).to receive(:trap) do |name, *args, &block|
      old = state[name]
      state[name] = args.any? ? args.first : block
      old
    end

    described_class.with_handlers do
      expect(state['TERM']).to be_a(Proc)
      expect(state['HUP']).to eq('IGNORE')
    end
    expect(state['TERM']).to eq('DEFAULT')
    expect(state['HUP']).to eq('IGNORE')
  end
end
