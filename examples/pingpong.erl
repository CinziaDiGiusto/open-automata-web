%% Ping-pong: two processes exchange N pings and pongs, then ping stops pong.
-module(pingpong).
-export([start/0]).

start() ->
    Pong = spawn(?MODULE, pong, []),
    register(pong, Pong),
    spawn(?MODULE, ping, [3]).

ping(0) ->
    pong ! finished;
ping(N) ->
    pong ! {ping, self()},
    receive
        pong -> ok
    end,
    ping(N - 1).

pong() ->
    receive
        finished ->
            ok;
        {ping, Ping} ->
            Ping ! pong,
            pong()
    end.
