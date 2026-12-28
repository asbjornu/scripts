# frozen_string_literal: true

require 'json'

RSpec.describe Octokit::Client do
  def json_response(body, headers = {})
    { status: 200, body: JSON.generate(body), headers: { 'Content-Type' => 'application/json' }.merge(headers) }
  end

  it 'loads through the GitHubStats library' do
    expect(defined?(GitHubStats)).to eq('constant')
    expect(described_class).to be_a(Class)
  end

  it 'authenticates requests with an access token' do
    client = described_class.new(access_token: 'test-token')
    stub_request(:get, 'https://api.github.com/user')
      .with(headers: { 'Authorization' => 'token test-token' })
      .to_return(json_response(login: 'octocat', id: 1))

    user = client.user

    expect(user).to be_a(Sawyer::Resource)
    expect(user.login).to eq('octocat')
    expect(user.id).to eq(1)
  end

  it 'lists repositories and follows pagination links when enabled' do
    client = described_class.new(access_token: 'test-token', auto_paginate: true)
    stub_request(:get, %r{https://api\.github\.com/users/octocat/repos})
      .to_return(
        json_response(
          [{ full_name: 'octocat/first', name: 'first' }],
          'Link' => '<https://api.github.com/users/octocat/repos?page=2>; rel="next"'
        )
      )
    stub_request(:get, %r{https://api\.github\.com/users/octocat/repos\?page=2})
      .to_return(json_response([{ full_name: 'octocat/second', name: 'second' }]))

    repositories = client.repositories('octocat')

    expect(repositories.map(&:full_name)).to eq(%w[octocat/first octocat/second])
    expect(a_request(:get, %r{https://api\.github\.com/users/octocat/repos\?page=2}))
      .to have_been_made.once
  end

  it 'raises a typed error for a missing repository' do
    client = described_class.new(access_token: 'test-token')
    stub_request(:get, 'https://api.github.com/repos/octocat/missing')
      .to_return(status: 404, body: JSON.generate(message: 'Not Found'))

    expect { client.repository('octocat/missing') }.to raise_error(Octokit::NotFound)
  end
end
