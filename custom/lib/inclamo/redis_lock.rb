# frozen_string_literal: true

require 'securerandom'

module Inclamo
  # One at a time across every process of the installation: the block runs only
  # while this caller holds `key`, and a holder that died lets go after
  # `seconds`. A holder releases its own lock only, never one that somebody else
  # took after it ran out.
  module RedisLock
    module_function

    # What the block answers, or :busy when somebody else holds the lock.
    def hold(key, seconds)
      owner = SecureRandom.hex(8)
      return :busy unless ::Redis::Alfred.set(key, owner, nx: true, ex: seconds.to_i)

      begin
        yield
      ensure
        ::Redis::Alfred.delete_if_equals(key, owner)
      end
    end
  end
end
