# A release whose helpdesk starts and never becomes healthy: its migrations
# run, and its health page is gone. Its workers have a scheduled job no other
# release has. For the test of the rollback.
ARG BASE
FROM ${BASE}
RUN rm custom/app/controllers/inclamo/health_controller.rb
COPY install_test_schedule.rb config/initializers/
