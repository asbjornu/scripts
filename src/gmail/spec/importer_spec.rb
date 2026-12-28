# frozen_string_literal: true

require 'json'
require 'tmpdir'

RSpec.describe Gmail::Importer do
  def build_service
    service = Google::Apis::GmailV1::GmailService.new
    authorization = Object.new
    def authorization.apply!(headers)
      headers['Authorization'] = 'Bearer test-token'
    end
    service.authorization = authorization
    service
  end

  def build_importer(service, folder, user_id: 'example@gmail.com')
    importer = described_class.allocate
    importer.instance_variable_set(:@folder, folder)
    importer.instance_variable_set(:@user_id, user_id)
    importer.instance_variable_set(:@gmail, service)
    importer
  end

  def json_response(body)
    { status: 200, body: JSON.generate(body), headers: { 'Content-Type' => 'application/json' } }
  end

  around do |example|
    Dir.mktmpdir('gmail-importer') do |dir|
      @folder = dir
      @client_id_file = File.join(dir, 'client_secret.json')
      @token_file = File.join(dir, 'tokens.yaml')
      File.write(@client_id_file, '{}')
      example.run
    end
  end

  describe '#initialize' do
    it 'rejects a folder that does not exist' do
      expect do
        described_class.new('/does/not/exist', 'example@gmail.com', @client_id_file, @token_file)
      end.to raise_error(ArgumentError, %r{Folder /does/not/exist does not exist})
    end

    it 'rejects a client ID file that does not exist' do
      expect do
        described_class.new(@folder, 'example@gmail.com', '/does/not/exist.json', @token_file)
      end.to raise_error(ArgumentError, %r{File /does/not/exist.json does not exist})
    end

    it 'rejects an invalid user ID' do
      expect do
        described_class.new(@folder, 'not-an-email', @client_id_file, @token_file)
      end.to raise_error(ArgumentError, /not a valid email address/)
    end

    it 'initializes the Gmail service when the arguments are valid' do
      allow_any_instance_of(described_class).to receive(:init_gmail).and_return(build_service)

      expect do
        described_class.new(@folder, 'example@gmail.com', @client_id_file, @token_file)
      end.not_to raise_error
    end
  end

  describe '#list_labels' do
    it 'lists the labels returned by the Gmail API' do
      stub_request(:get, %r{/gmail/v1/users/example@gmail\.com/labels})
        .to_return(json_response(labels: [{ id: 'Label_1', name: 'Inbox' },
                                          { id: 'Label_2', name: 'Work' }]))
      importer = build_importer(build_service, @folder)

      expect { importer.list_labels }.to output("Label_1: Inbox\nLabel_2: Work\n").to_stdout
      expect(a_request(:get, %r{/gmail/v1/users/example@gmail\.com/labels})
        .with(headers: { 'Authorization' => 'Bearer test-token' })).to have_been_made.once
    end
  end

  describe '#import!' do
    it 'uploads each mime file and applies the configured labels' do
      File.write(File.join(@folder, 'message.mime'), "From: sender@example.com\r\n\r\nBody\r\n")
      stub_import_requests
      importer = build_importer(build_service, @folder)

      expect { importer.import! }.to output(/message\.mime successfully imported:\n  ID: msg-1\./).to_stdout

      expect(a_request(:post, %r{/upload/gmail/v1/users/example@gmail\.com/messages/import})
        .with(headers: {
                'X-Goog-Upload-Command' => 'start',
                'X-Goog-Upload-Header-Content-Type' => 'message/rfc822'
              })).to have_been_made.once
      expect(a_request(:post, 'https://gmail.googleapis.com/upload/session/abc123')
        .with(headers: {
                'X-Goog-Upload-Command' => 'upload, finalize',
                'Content-Type' => 'message/rfc822'
              })).to have_been_made.once
      expect(a_request(:post, %r{/gmail/v1/users/example@gmail\.com/messages/msg-1/modify})
        .with(body: JSON.generate(addLabelIds: %w[Label_123 Label_456]))).to have_been_made.once
    end

    it 'reports upload errors without raising' do
      File.write(File.join(@folder, 'broken.mime'), 'not a message')
      stub_request(:post, %r{/upload/gmail/v1/users/.*/messages/import})
        .to_return(status: 400, body: 'bad request')
      importer = build_importer(build_service, @folder)

      expect { importer.import! }.to output(/Error importing .*broken\.mime/).to_stdout
    end
  end

  describe 'request objects' do
    it 'serializes a ModifyMessageRequest with the Gmail API field names' do
      request = Google::Apis::GmailV1::ModifyMessageRequest.new(add_label_ids: %w[Label_123])

      expect(request.to_json).to eq('{"addLabelIds":["Label_123"]}')
    end

    it 'exposes Label attributes from the generated client' do
      label = Google::Apis::GmailV1::Label.new(id: 'Label_123', name: 'Inbox')

      expect(label.id).to eq('Label_123')
      expect(label.name).to eq('Inbox')
    end
  end

  def stub_import_requests
    stub_request(:post, %r{/upload/gmail/v1/users/example@gmail\.com/messages/import})
      .to_return(
        status: 200,
        headers: {
          'X-Goog-Upload-Status' => 'active',
          'X-Goog-Upload-URL' => 'https://gmail.googleapis.com/upload/session/abc123',
          'X-Goog-Upload-Size-Received' => '0'
        }
      )
    stub_request(:post, 'https://gmail.googleapis.com/upload/session/abc123')
      .to_return(
        status: 200,
        body: JSON.generate(id: 'msg-1', label_ids: []),
        headers: {
          'Content-Type' => 'application/json',
          'X-Goog-Upload-Status' => 'final'
        }
      )
    stub_request(:post, %r{/gmail/v1/users/example@gmail\.com/messages/msg-1/modify})
      .to_return(json_response(id: 'msg-1', label_ids: %w[Label_123 Label_456]))
  end
end
