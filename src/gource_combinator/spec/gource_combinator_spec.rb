# frozen_string_literal: true

require 'base64'
require 'json'
require 'tmpdir'

RSpec.describe Gource::Combinator do
  def json_response(body)
    { status: 200, body: JSON.generate(body), headers: { 'Content-Type' => 'application/json' } }
  end

  def github_client(credentials)
    described_class.send(:github_client, credentials)
  end

  describe '.github_client' do
    it 'builds an Octokit client from an access token' do
      client = github_client(access_token: 'test-token')

      expect(client).to be_a(Octokit::Client)
      expect(client.access_token).to eq('test-token')
    end

    it 'authenticates the access token with the GitHub API' do
      stub_request(:get, 'https://api.github.com/user')
        .with(headers: { 'Authorization' => 'token test-token' })
        .to_return(json_response(login: 'octocat'))
      client = github_client(access_token: 'test-token')

      expect(client.user.login).to eq('octocat')
    end

    it 'reads credentials from a netrc file' do
      Dir.mktmpdir('gource-netrc') do |dir|
        netrc_file = File.join(dir, '.netrc')
        File.write(netrc_file, "machine api.github.com login netrc-user password secret\n")
        File.chmod(0o600, netrc_file)
        original = Octokit.netrc_file
        Octokit.netrc_file = netrc_file
        credentials = Base64.strict_encode64('netrc-user:secret')
        stub_request(:get, 'https://api.github.com/user')
          .with(headers: { 'Authorization' => "Basic #{credentials}" })
          .to_return(json_response(login: 'netrc-user'))

        begin
          client = github_client(netrc: true)

          expect(client.login).to eq('netrc-user')
        ensure
          Octokit.netrc_file = original
        end
      end
    end

    it 'builds a basic authentication client from a username and password' do
      client = github_client(login: 'octocat', password: 'secret')

      expect(client).to be_a(Octokit::Client)
      expect(client.login).to eq('octocat')
    end
  end

  describe '.combine' do
    it 'fetches repositories with Octokit and passes them to the cloner' do
      owner = 'octocat'
      repos = [
        { full_name: 'octocat/hello-world', name: 'hello-world', clone_url: 'https://github.com/octocat/hello-world.git' },
        { full_name: 'octocat/spoon-knife', name: 'spoon-knife', clone_url: 'https://github.com/octocat/spoon-knife.git' }
      ]
      stub_request(:get, %r{https://api\.github\.com/users/#{owner}/repos})
        .with(headers: { 'Authorization' => 'token test-token' })
        .to_return(json_response(repos))
      allow(described_class).to receive(:clone)

      expect { described_class.combine(owner, access_token: 'test-token') }
        .to output(/Fetching repositories for octocat\./).to_stdout

      expect(described_class).to have_received(:clone) do |fetched|
        expect(fetched.map(&:full_name)).to eq(%w[octocat/hello-world octocat/spoon-knife])
        expect(fetched.first).to be_a(Sawyer::Resource)
      end
    end

    it 'fetches only the first page when auto pagination is disabled' do
      stub_request(:get, %r{https://api\.github\.com/users/octocat/repos})
        .to_return(json_response([{ full_name: 'octocat/only', name: 'only', clone_url: 'https://github.com/octocat/only.git' }]))
      allow(described_class).to receive(:clone)

      described_class.combine('octocat', access_token: 'test-token')

      expect(a_request(:get, %r{https://api\.github\.com/users/octocat/repos})).to have_been_made.once
    end
  end
end
