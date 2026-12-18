%% Ping-pong: two registered processes exchange N pings and pongs, then
%% ping stops pong. Each process sends to the other by its registered
%% name, so the network is static.
-module(pingpong).
-export([start/0]).

start() ->
    register(pong, spawn(?MODULE, pong, [])),
    register(ping, spawn(?MODULE, ping, [3])).

ping(0) ->
    pong ! finished;
ping(N) ->
    pong ! ping,
    receive
        pong -> ok
    end,
    ping(N - 1).

pong() ->
    receive
        finished ->
            ok;
        ping ->
            ping ! pong,
            pong()
    end.
