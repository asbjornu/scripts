# frozen_string_literal: true

RSpec.describe MediaCompressor::Transaction do
  it 'keeps rollback retryable until it succeeds or reports completion' do
    attempts = 0
    raising = described_class.new(
      commit: -> {},
      cleanup: -> {},
      rollback: lambda do
        attempts += 1
        raise 'rollback failed' if attempts == 1
      end
    )
    expect { raising.rollback }.to raise_error(RuntimeError, 'rollback failed')
    expect { raising.rollback }.not_to raise_error
    expect(attempts).to eq(2)

    attempts = 0
    retrying = described_class.new(
      commit: -> {},
      cleanup: -> {},
      rollback: lambda do
        attempts += 1
        attempts > 1
      end
    )
    3.times { retrying.rollback }
    expect(attempts).to eq(2)
  end

  it 'sanitizes recovery cleanup warnings' do
    transaction = described_class.new(
      commit: -> {},
      cleanup: -> { raise Errno::EACCES, "remove\e[31m failed" },
      rollback: -> {}
    )
    transaction.commit

    stderr = capture_stderr { transaction.cleanup }

    expect(stderr).not_to include("\e")
    expect(stderr).to include('Could not clean up recovery file')
    expect(stderr).to include('remove\\e[31m failed')
  end
end
