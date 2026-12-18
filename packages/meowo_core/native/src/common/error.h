#pragma once

#include <stdexcept>
#include <string>
#include <utility>

namespace meowo {

// Every failure that reaches the Dart layer has a stable, machine-readable
// code and a human-readable fallback message. The UI translates known codes;
// the message is only shown verbatim for unexpected errors.
class CoreError : public std::runtime_error {
 public:
  CoreError(std::string code, std::string message)
      : std::runtime_error(message),
        code_(std::move(code)),
        message_(std::move(message)) {}

  const std::string& code() const { return code_; }
  const std::string& message() const { return message_; }

 private:
  std::string code_;
  std::string message_;
};

}  // namespace meowo
