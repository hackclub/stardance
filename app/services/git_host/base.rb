module GitHost
  class Base
    # Without these, Faraday waits about a minute on a stuck request, and one
    # slow git host can hold up the page or job that asked.
    OPEN_TIMEOUT = 5
    READ_TIMEOUT = 15

    attr_reader :repo_url, :owner, :repo

    def initialize(repo_url)
      @repo_url = repo_url
      parse_url!
    end

    def self.for(repo_url)
      return nil if repo_url.blank?

      provider_class = [
        GitHost::Github,
        GitHost::GitCli
      ].find { |klass| klass.handles?(repo_url) }

      provider_class&.new(repo_url)
    end

    def self.handles?(url)
      raise NotImplementedError
    end

    def fetch_commits(since: nil, before: nil, per_page: 100)
      raise NotImplementedError
    end

    def fetch_commit(sha)
      raise NotImplementedError
    end

    def fetch_filenames
      raise NotImplementedError
    end

    def fetch_languages
      nil
    end

    def provider_name
      raise NotImplementedError
    end

    protected

    def parse_url!
      raise NotImplementedError
    end

    def normalize_commit(raw_commit)
      raise NotImplementedError
    end

    def http_get(url, headers: {})
      response = Faraday.get(url) do |req|
        req.options.open_timeout = OPEN_TIMEOUT
        req.options.timeout = READ_TIMEOUT
        req.headers["Accept"] = "application/json"
        req.headers["User-Agent"] = "Stardance/1.0"
        headers.each { |k, v| req.headers[k] = v }
      end

      return nil unless response.success?

      JSON.parse(response.body)
    rescue JSON::ParserError, Faraday::Error => e
      Rails.logger.error("GitHost request failed: #{e.message}")
      nil
    end
  end
end
