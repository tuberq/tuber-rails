# What bin/jobs works, until it's sent TERM. The server's address is in TUBER_URL.

# Each thread that uses the database needs a connection: see pool in config/database.yml.
active_job queues: :default, threads: 3

# Queues can have weights, which share out the threads' time:
#
#   active_job queues: { default: 10, mailers: 5, slow: 2 }, threads: 3
#
# Jobs that ActiveJob can't work, such as many at once, go to a block:
#
#   lane tubes: "search-updates", batch: 1000, retries: 5 do |jobs|
#     SearchIndex.push(jobs.map(&:body))
#   end
#
# Limits for the keys of concurrency: and rate:, unless they have one already:
#
#   on_connect do |client|
#     client.cons.default("supplier", limit: 4)
#     client.rates.default("supplier", interval: 500) # milliseconds
#   end
#
# Seconds that running jobs have to finish once it's told to stop, 8 unless set:
#
#   shutdown_timeout 25
