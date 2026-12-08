let
  user = "age1cx737n6lz4z2xwsqmj3wrecgzg6dyac8r8jffm2y0kqen3fr54vqp70set";
in
{
  "mihomo-config.yaml.age" = {
    publicKeys = [ user ];
    armor = true;
  };
  "easytier-network.env.age" = {
    publicKeys = [ user ];
    armor = true;
  };
  "github-token.age" = {
    publicKeys = [ user ];
    armor = true;
  };
}
