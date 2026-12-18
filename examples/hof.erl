-module(hof).
-export([greet/0]).

recv() ->
    receive
        _ -> done
    end.

greet() ->
    Parent = self(),
    Fun = fun() ->
        receive
            _ -> done
        end
    end,
    A = spawn(fun() -> recv(), Parent ! hello2 end),
    A ! hello1,
    B = spawn(fun() -> Fun(), Parent ! hello4 end),
    B ! hello3,
    recv(),
    Fun().
