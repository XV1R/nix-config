# Personal values shared across modules. Declared as options so any module
# can read them via config.var — this is the proper version of "just a variable".
{lib, ...}: {
  options.var = {
    git = {
      name = lib.mkOption {
        type = lib.types.str;
        description = "Author name for git and jujutsu";
      };
      email = lib.mkOption {
        type = lib.types.str;
        description = "Author email for git and jujutsu";
      };
    };
    loginKey = lib.mkOption {
      type = lib.types.str;
      description = "Public SSH key authorized for xavier (and root, where deploy-rs activates) on every NixOS host";
    };
  };

  config.var = {
    git = {
      name = "XV1R";
      email = "xavytron@gmail.com";
    };
    # Public half only; the private key never leaves saturn.
    loginKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMkIT98PkNRMQNRrkhlER5GZGmcdJGPoACj4BGEBFJjp xavier@saturn";
  };
}
