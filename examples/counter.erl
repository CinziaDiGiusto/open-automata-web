-module(counter).
-export([main/0]).

main() ->
    Partner = spawn(fun start/0),
    Partner ! {partner, self()},
    Partner ! 5,
    counter(Partner).

start() ->
    receive
        {partner, Other} -> counter(Other)
    end.

counter(Other) ->
    receive
        0 ->
            done;
        1 ->
            Other ! 0,
            done;
        N when is_integer(N) ->
            Other ! N - 1,
            counter(Other)
    end.
